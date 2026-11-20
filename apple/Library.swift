import Foundation
import Darwin
import SwiftUI
import GameController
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
    private var timer: DispatchSourceTimer?
    private var menuOpen = false
    private var backgrounded = false
    private var held: UInt16 = 0
    private var touchButtons: UInt16 = 0
    private var touchAxes: (Int16,Int16,Int16,Int16) = (0,0,0,0)
    func setTouchPad(_ buttons:UInt16,_ lx:Int16,_ ly:Int16,_ rx:Int16,_ ry:Int16) {
        worker.async {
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
    }
    func discoverFileSharingFolders() {
        let docs=fm.urls(for:.documentDirectory,in:.userDomainMask)[0]
        let folders=(try? fm.contentsOfDirectory(at:docs,includingPropertiesForKeys:[.isDirectoryKey],options:[.skipsHiddenFiles])) ?? []
        localDiscFolders=folders.filter { folder in
            (try? fm.contentsOfDirectory(at:folder,includingPropertiesForKeys:nil,options:[.skipsHiddenFiles]))?.contains(where: {$0.pathExtension.lowercased()=="cue"})==true
        }.sorted {$0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending}
    }
    private func refresh() {
        installed = catalog.filter { fm.fileExists(atPath:library.appendingPathComponent($0.id+"/receipt.json").path) }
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
        worker.async { if down {self.held |= 1<<bit} else {self.held &= ~(1<<bit)} }
    }
    private func physical() -> UInt16 {
        guard let p=GCController.controllers().compactMap({$0.extendedGamepad}).first else {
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
        worker.async { ps_set_enhanced_video(enabled ? 1 : 0) }
    }
    func play(_ revision: Revision) {
        guard !launching,playing==nil,progress==nil else {return}
        let enhanced = TemporalUpscaler.supported && UserDefaults.standard.bool(forKey: "temporalUpscaling")
        launching=true; message="Verifying "+revision.title+"…"
        worker.async {
            do {
                let root=self.library.appendingPathComponent(revision.id)
                let info=try Disc.inspect(root)
                guard try info.match(self.catalog).id==revision.id else {throw DiscError("Installed revision mismatch.")}
                let saves=self.library.appendingPathComponent("Cards/"+revision.id)
                try self.fm.createDirectory(at:saves,withIntermediateDirectories:true)
                self.resetInput()
                ps_set_enhanced_video(enhanced ? 1 : 0)
                guard ps_start(revision.id,root.appendingPathComponent(info.cue).path,saves.path,ps_audio_feed) != 0 else {throw DiscError(String(cString:ps_error()))}
                #if os(iOS)
                try? AVAudioSession.sharedInstance().setCategory(.playback)
                try? AVAudioSession.sharedInstance().setActive(true)
                #endif
                ps_audio_start()
                DispatchQueue.main.async {self.picture=nil; self.playing=revision; self.launching=false;self.message=""}
                let timer=DispatchSource.makeTimerSource(queue:self.worker)
                self.timer=timer
                self.updateTimer()
                #if targetEnvironment(simulator)
                var index=0
                let proof=SimulatorProof(revision.id)
                #endif
                let presentationSlot = DispatchSemaphore(value: 1)
                var presentedSerial: UInt64?
                var lastPicture: VideoFrame?
                timer.setEventHandler { [weak self = self] in
                    guard let self=self else {return}
                    let input=self.held | self.touchButtons | self.physical()
                    #if targetEnvironment(simulator)
                    for _ in 0..<proof.batch {
                        if ps_frame(input | proof.buttons(index))==0 {self.closeGame(String(cString:ps_error()));return}
                        index+=1
                    }
                    #else
                    if ps_frame(input)==0 {self.closeGame(String(cString:ps_error()));return}
                    #endif
                    let w=Int(ps_width()), h=Int(ps_height())
                    guard w>0,h>0,let raw=ps_pixels() else {return}
                    let serial = ps_video_serial()
                    if lastPicture?.serial != serial {
                        let frame = VideoFrame(pixels: Data(bytes: raw, count: w*h*4), width: w, height: h,
                                               grid: Int(ps_sample_grid()), serial: serial)
                        lastPicture = frame
                    }
                    if let frame = lastPicture, presentedSerial != frame.serial,
                       presentationSlot.wait(timeout: .now()) == .success {
                        presentedSerial = frame.serial
                        DispatchQueue.main.async {
                            self.picture = frame
                            presentationSlot.signal()
                        }
                    }
                    #if targetEnvironment(simulator)
                    if proof.enabled, let image = lastPicture?.image { proof.capture(image, frame: index) }
                    #endif
                }
                timer.resume()
            } catch {self.closeGame(error.localizedDescription)}
        }
    }
    private func closeGame(_ reason:String) {
        timer?.cancel();timer=nil;menuOpen=false;resetInput();ps_end();ps_audio_stop()
        DispatchQueue.main.async {self.playing=nil;self.picture=nil;self.launching=false;self.message=reason}
    }
    func stop() {worker.async {self.closeGame("")}}
    func suspend(_ pause:Bool) {
        worker.async {self.backgrounded=pause; self.updateTimer()}
    }
    func setMenuOpen(_ open:Bool) {
        worker.async {self.menuOpen=open; self.updateTimer()}
    }
    private func updateTimer() {
        guard let timer else {return}
        resetInput()
        timer.schedule(deadline:backgrounded || menuOpen ? .distantFuture : .now(),repeating:.nanoseconds(16_683_350))
    }
}
