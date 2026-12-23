import Foundation
import Darwin
import SwiftUI
import GameController
import PSTouchUI
import PSTouchSaves
import PSTouchLauncher
#if os(iOS)
import AVFAudio
#endif

final class Library: ObservableObject {
    @Published var installed: [Revision] = []
    @Published var localDiscFolders:[URL]=[]
    @Published var message = ""
    @Published var progress: Double?
    @Published var playing: Revision?
    @Published var picture: VideoFrame?
    @Published var launching = false
    let catalog: [Revision]
    let library: URL
    private let worker = DispatchQueue(label:"org.nfsrecomp.ps1.game",qos:.userInteractive)
    private var syncedSaves: (slot: String, folder: URL)?  // the card folder being synced with other devices while it plays
    private var menuOpen = false
    private var backgrounded = false
    private var held: UInt16 = 0
    private var touchButtons: UInt16 = 0
    private var touchAxes: (Int16,Int16,Int16,Int16) = (0,0,0,0)
    func setTouchPad(_ buttons:UInt16,_ lx:Int16,_ ly:Int16,_ rx:Int16,_ ry:Int16) {
        game {
            self.touchButtons=buttons
            self.touchAxes=(lx,ly,rx,ry)
        }
    }
    private func resetInput() {
        held=0; touchButtons=0; touchAxes=(0,0,0,0)
    }
    private let fm = FileManager.default
    init() {
        catalog = (try? JSONDecoder().decode([Revision].self, from: Data(contentsOf: Bundle.main.url(forResource:"Catalog",withExtension:"json")!))) ?? []
        library = FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask)[0].appendingPathComponent("NFS PS1")
        try? fm.createDirectory(at:library,withIntermediateDirectories:true)
        // A stopped import never becomes visible. Only this serial host writes staging.
        if let old=try? fm.contentsOfDirectory(at: library,includingPropertiesForKeys:nil) {
            for child in old where child.lastPathComponent.hasPrefix(".import-") { try? fm.removeItem(at:child) }
        }
        refresh()
        PhonePad.prepare()
    }
    func discoverFileSharingFolders() {
        let docs=fm.urls(for:.documentDirectory,in:.userDomainMask)[0]
        let folders=(try? fm.contentsOfDirectory(at:docs,includingPropertiesForKeys:[.isDirectoryKey],options:[.skipsHiddenFiles])) ?? []
        localDiscFolders=folders.filter { folder in
            (try? fm.contentsOfDirectory(at:folder,includingPropertiesForKeys:nil,options:[.skipsHiddenFiles]))?.contains(where: {$0.pathExtension.lowercased()=="cue"})==true
        }.sorted {$0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending}
    }
    func refresh() {
        installed = catalog.filter { fm.fileExists(atPath:library.appendingPathComponent($0.id+"/receipt.json").path) }
    }
    /// Every imported disc on this device for the launcher's Storage rows, including discs this
    /// build has no module for (so an older import never hides its space). Cards/ is not touched.
    var storedGames: [StoredGame] {
        let folders=(try? fm.contentsOfDirectory(at:library,includingPropertiesForKeys:nil,options:[.skipsHiddenFiles])) ?? []
        return folders.filter { fm.fileExists(atPath:$0.appendingPathComponent("receipt.json").path) }.map { folder in
            let id=folder.lastPathComponent, known=catalog.first { $0.id==id }
            return StoredGame(id:id,title:known?.title ?? id,folders:[folder],playable:known != nil,savesKept:true)
        }
    }
    func importDisc(_ folder: URL) {
        guard progress==nil, playing==nil, !launching else {return}
        message="Checking disc…"; progress=0
        let scoped=folder.startAccessingSecurityScopedResource()
        worker.async {
            defer { if scoped {folder.stopAccessingSecurityScopedResource()} }
            let stage=self.library.appendingPathComponent(".import-"+UUID().uuidString)
            do {
                try self.fm.createDirectory(at:stage,withIntermediateDirectories:false)
                defer { try? self.fm.removeItem(at:stage) }
                var result: Result<(Revision,DiscInfo),Error>?
                var coordination: NSError?
                NSFileCoordinator().coordinate(readingItemAt:folder,options:[],error:&coordination) { url in
                    result=Result {
                        var previous = -1
                        let info=try Disc.inspect(url,copyTo:stage) { value in
                            let percent=Int(value*100)
                            if percent != previous { previous=percent; DispatchQueue.main.async { self.progress=value } }
                        }
                        return (try info.match(self.catalog),info)
                    }
                }
                if let e=coordination {throw e}
                guard let (revision,info)=try result?.get() else {throw DiscError("Files could not coordinate access to that folder.")}
                try JSONEncoder().encode(info).write(to:stage.appendingPathComponent("receipt.json"),options:.atomic)
                let final=self.library.appendingPathComponent(revision.id)
                var url=stage, rv=URLResourceValues(); rv.isExcludedFromBackup=true; try url.setResourceValues(rv)
                if self.fm.fileExists(atPath:final.path) {
                    guard renameatx_np(AT_FDCWD,stage.path,AT_FDCWD,final.path,UInt32(RENAME_SWAP))==0 else {
                        throw POSIXError(POSIXErrorCode(rawValue:errno) ?? .EIO)
                    }
                } else {try self.fm.moveItem(at:stage,to:final)}
                DispatchQueue.main.async {self.refresh();self.progress=nil;self.message="Imported "+revision.title; self.play(revision)}
            } catch { DispatchQueue.main.async {self.progress=nil;self.message=error.localizedDescription} }
        }
    }
    func setPad(_ bit: Int, _ down: Bool) {
        game { if down {self.held |= 1<<bit} else {self.held &= ~(1<<bit)} }
    }
    private func physical() -> UInt16 {
        guard let p=PhonePad.controllers().compactMap({$0.extendedGamepad}).first else {
            let (lx,ly,rx,ry)=touchAxes
            ps_set_sticks(lx,ly,rx,ry)
            return 0
        }
        let d=p.dpad, left=p.leftThumbstick, right=p.rightThumbstick
        func axis(_ value: Float, _ touch: Int16) -> Int16 {
            let hardware = Int16((min(1, max(-1, value)) * 32767).rounded())
            return abs(Int(hardware)) > abs(Int(touch)) ? hardware : touch
        }
        let (lx, ly, rx, ry) = touchAxes
        ps_set_sticks(axis(left.xAxis.value, lx), axis(-left.yAxis.value, ly),
                      axis(right.xAxis.value, rx), axis(-right.yAxis.value, ry))
        let inputs=[p.buttonA.isPressed,p.buttonX.isPressed,p.buttonOptions?.isPressed==true,p.buttonMenu.isPressed,d.up.isPressed,d.down.isPressed,d.left.isPressed,d.right.isPressed,p.buttonB.isPressed,p.buttonY.isPressed,p.leftShoulder.isPressed,p.rightShoulder.isPressed,p.leftTrigger.isPressed,p.rightTrigger.isPressed,p.leftThumbstickButton?.isPressed==true,p.rightThumbstickButton?.isPressed==true]
        return inputs.enumerated().reduce(0) { $1.element ? $0 | (1<<$1.offset) : $0 }
    }
    func setEnhancedVideo(_ enabled: Bool) {
        game { ps_set_enhanced_video(enabled ? 1 : 0) }
    }
    func play(_ revision: Revision) {
        guard !launching,playing==nil,progress==nil else {return}
        DisplaySettings.prepare()
        let enhanced = DisplaySettings.enhanced
        launching=true; message="Verifying "+revision.title+"…"
        worker.async {
            do {
                let root=self.library.appendingPathComponent(revision.id)
                let info=try Disc.inspect(root)
                guard try info.match(self.catalog).id==revision.id else {throw DiscError("Installed revision mismatch.")}
                var saves=self.library.appendingPathComponent("Cards/"+revision.id)
                if let bench=Bench.shared, bench.freshCards { saves=bench.cards }
                try self.fm.createDirectory(at:saves,withIntermediateDirectories:true)
                // Cross-device saves: bring in newer cards from another device before the game opens them (asking
                // when both changed), then send them out while it plays and when it closes. Bench cards stay local.
                let slot="ps1."+revision.id, syncing=saves.path.hasPrefix(self.library.path) && PSTouchSaveSync.shared.isOn
                if syncing {
                    DispatchQueue.main.async { self.message="Syncing saves…" }
                    let synced=DispatchSemaphore(value:0)
                    DispatchQueue.main.async {
                        PSTouchSaveSync.shared.prepareAsking(slot:slot,directory:saves) { result in
                            NSLog("PSTouchSaves %@: %@",slot,result.message); synced.signal()
                        }
                    }
                    synced.wait()
                }
                self.resetInput()
                ps_set_enhanced_video(enhanced ? 1 : 0)
                ps_set_gpu_backend(DisplaySettings.metalDrawing ? 1 : 0)
                guard ps_start(revision.id,root.appendingPathComponent(info.cue).path,saves.path,ps_audio_feed) != 0 else {throw DiscError(String(cString:ps_error()))}
                #if os(iOS)
                let session=AVAudioSession.sharedInstance()
                try? session.setCategory(.playback)
                try? session.setPreferredSampleRate(44100)
                try? session.setPreferredIOBufferDuration(0.010)
                try? session.setActive(true)
                DispatchQueue.main.async { self.watchAudioSession() }
                #endif
                ps_audio_start()
                FrameMailbox.shared.reset()
                if syncing { self.syncedSaves=(slot,saves); PSTouchSaveSync.shared.watch(slot:slot,directory:saves) }
                DispatchQueue.main.async {self.picture=nil; self.playing=revision; self.launching=false;self.message=""}
                self.startLoop(revision)
            } catch {self.closeGame(error.localizedDescription)}
        }
    }

    // MARK: Game thread
    //
    // One thread runs the game. It waits for an exact time (mach_wait_until) instead of
    // a coalescing timer, keeps a fixed 60 Hz grid, nudges that grid to sit halfway
    // between screen refreshes, and catches up after a late frame by skipping drawing
    // (game and sound keep running) rather than slowing the game down.
    // Everything that touches the core goes through game { } so calls stay serial.
    private let inboxLock = NSLock()
    private var inbox: [() -> Void] = []
    private var loopRunning = false
    private var loopStop = false
    private let wake = DispatchSemaphore(value: 0)

    private func game(_ job: @escaping () -> Void) {
        inboxLock.lock()
        if loopRunning {
            inbox.append(job); inboxLock.unlock(); wake.signal()
        } else {
            inboxLock.unlock(); worker.async(execute: job)
        }
    }
    private func drainInbox() {
        inboxLock.lock(); let jobs=inbox; inbox=[]; inboxLock.unlock()
        jobs.forEach { $0() }
    }
    private func startLoop(_ revision: Revision) {
        inboxLock.lock(); loopRunning=true; loopStop=false; inboxLock.unlock()
        let thread=Thread { [weak self] in self?.runLoop(revision) }
        thread.name="org.nfsrecomp.ps1.game"
        thread.qualityOfService = .userInteractive
        thread.stackSize = 8 << 20
        thread.start()
    }
    private static let ticksPerSecond: Double = {
        var info=mach_timebase_info_data_t(); mach_timebase_info(&info)
        return 1e9 * Double(info.denom) / Double(info.numer)
    }()
    private static func now() -> Double { Double(mach_absolute_time()) / ticksPerSecond }

    // Ask the scheduler for real-time treatment: wake on time each frame instead of
    // after the normal timer slack. Needs up to `work` of CPU inside each `period`.
    private static func makeRealtime(period: Double, work: Double) {
        var policy = thread_time_constraint_policy_data_t(
            period: UInt32(period * ticksPerSecond), computation: UInt32(work * ticksPerSecond),
            constraint: UInt32(period * 0.8 * ticksPerSecond), preemptible: 1)
        let count = mach_msg_type_number_t(MemoryLayout<thread_time_constraint_policy_data_t>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &policy) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                thread_policy_set(pthread_mach_thread_np(pthread_self()), thread_policy_flavor_t(THREAD_TIME_CONSTRAINT_POLICY), $0, count)
            }
        }
        if result != KERN_SUCCESS { NSLog("PS1 real-time thread policy failed: \(result)") }
    }

    private func runLoop(_ revision: Revision) {
        let legacy = ProcessInfo.processInfo.environment["PS1_LEGACY_PACING"] == "1"
        let proof=SimulatorProof(revision.id)
        let bench=Bench.shared
        let fastUntil = bench?.fastForwardFrames ?? 0
        var index=0
        var lastPicture: VideoFrame?
        let fps = ps_fps()
        // 59.94 and 60 both lock to a 60 Hz screen. PAL stays at 50.
        let period = 1.0 / (abs(fps - 60) < 0.5 ? 60.0 : fps)
        if !legacy && ProcessInfo.processInfo.environment["PS1_NO_REALTIME"] != "1" {
            Self.makeRealtime(period: period, work: period * 0.5)
        }
        var next = Self.now()
        var workAverage = 0.0   // smoothed time from frame start to the new picture being ready
        var wasPaused = false
        bench?.begin(fps: fps)
        while true {
            drainInbox()
            if loopStop { break }
            if backgrounded || menuOpen {
                if !wasPaused { ps_audio_pause(1); wasPaused=true; resetInput() }
                wake.wait()
                continue
            }
            if wasPaused { wasPaused=false; ps_audio_pause(0); next=Self.now() }
            let start = Self.now()
            let fast = index < fastUntil
            var late = (start - next) / period
            if late > 6 || fast { next = start; late = 0 }   // long stall: start a new grid, no burst
            // A late loop skips drawing for this frame so the next one is on time.
            let skip = !legacy && (late >= 1 || fast)
            let input=held | touchButtons | physical()
            var batch = 1
            #if targetEnvironment(simulator)
            batch = proof.batch
            #endif
            var failed = false
            for _ in 0..<batch {
                if ps_frame_ex(input | proof.buttons(index), skip ? 1 : 0)==0 { failed=true; break }
                PerformanceStats.gameFrame(drawn: !skip)
                index+=1
            }
            if failed { closeGame(String(cString:ps_error())); break }
            let w=Int(ps_width()), h=Int(ps_height())
            if !skip, w>0, h>0, let raw=ps_pixels() {
                let serial=ps_video_serial()
                if lastPicture?.serial != serial {
                    let frame=VideoFrame(pixels:Data(bytes:raw,count:w*h*4),width:w,height:h,
                                         grid:Int(ps_sample_grid()),serial:serial)
                    let first = lastPicture == nil || lastPicture?.width != w || lastPicture?.height != h
                    lastPicture=frame
                    FrameMailbox.shared.put(frame)
                    if first { DispatchQueue.main.async { self.picture=frame } }
                }
            }
            #if targetEnvironment(simulator)
            if proof.enabled, let image=lastPicture?.image { proof.capture(image,frame:index) }
            #endif
            let end = Self.now()
            if !fast && !skip { workAverage = workAverage == 0 ? end - start : workAverage + (end - start - workAverage) * 0.05 }
            if !fast { bench?.frame(index: index, work: end-start, late: max(0, start-next), skipped: skip) }
            if let bench, bench.takePause() {
                // Test only: the same path as leaving the app, for 3 seconds.
                DispatchQueue.main.async {
                    self.suspend(true)
                    DispatchQueue.main.asyncAfter(deadline: .now() + 3) { self.suspend(false) }
                }
            }
            if bench?.finished == true { bench?.finish(); exit(0) }
            if fast { continue }
            next += period
            if legacy {
                next = max(next, end)
            } else if let clock = FrameMailbox.shared.displayClock(), abs(clock.interval - period) < period * 0.01 {
                // Phase lock: the new picture should be ready halfway between two screen
                // refreshes, so the screen never races the game for it. On a phone the
                // frame takes ~8 ms, so locking the start instead lands it on the refresh.
                var phase = (next + workAverage - clock.last).truncatingRemainder(dividingBy: period)
                if phase < 0 { phase += period }
                var error = phase - period / 2
                if error > period / 2 { error -= period }
                next -= error * 0.05
            }
            let ahead = next - Self.now()
            if ahead > 0 { mach_wait_until(UInt64(next * Self.ticksPerSecond)) }
        }
        inboxLock.lock(); loopRunning=false; let left=inbox; inbox=[]; inboxLock.unlock()
        left.forEach { $0() }
    }
    private func closeGame(_ reason:String) {
        inboxLock.lock(); loopStop=true; inboxLock.unlock(); wake.signal()
        menuOpen=false;resetInput();ps_end();ps_audio_stop()
        if let (slot,folder)=syncedSaves { syncedSaves=nil; PSTouchSaveSync.shared.stopWatching(slot:slot,directory:folder) }  // sends the closed cards
        FrameMailbox.shared.reset()
        DispatchQueue.main.async {self.playing=nil;self.picture=nil;self.launching=false;self.message=reason}
    }
    func stop() {game {self.closeGame("")}}
    func suspend(_ pause:Bool) {
        #if os(iOS)
        if !pause { try? AVAudioSession.sharedInstance().setActive(true) }
        #endif
        game {self.backgrounded=pause; if !pause { self.resetInput() }}
    }
    #if os(iOS)
    private var audioObservers: [NSObjectProtocol] = []
    private func watchAudioSession() {
        guard audioObservers.isEmpty else { return }
        let center = NotificationCenter.default
        audioObservers.append(center.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] note in
            guard let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
                  AVAudioSession.InterruptionType(rawValue: raw) == .ended else { return }
            try? AVAudioSession.sharedInstance().setActive(true)
            self?.game { ps_audio_restart() }
        })
        audioObservers.append(center.addObserver(forName: AVAudioSession.mediaServicesWereResetNotification, object: nil, queue: .main) { [weak self] _ in
            let session = AVAudioSession.sharedInstance()
            try? session.setCategory(.playback); try? session.setActive(true)
            self?.game { ps_audio_stop(); ps_audio_start() }
        })
    }
    #endif
    func setMenuOpen(_ open:Bool) {
        game {self.menuOpen=open; self.resetInput()}
    }
}
