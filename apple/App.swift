import SwiftUI
import PSTouchLauncher
import PSTouchUI
import PSTouchSavesUI
import UniformTypeIdentifiers

@main
struct PS1Launcher: App {
    @StateObject var library=Library()
    init() { DisplaySettings.registerMenu() }
    #if os(iOS)
    @UIApplicationDelegateAdaptor(TabletPlayOrientation.self) private var orientation
    #endif
    @Environment(\.scenePhase) var phase
    var body: some Scene {
        WindowGroup {
            Launcher().environmentObject(library)
                .onChange(of:phase) {library.suspend($0 != .active)}
        }
        #if os(macOS)
        .defaultSize(width:840,height:650)
        #endif
    }
}

struct Launcher: View {
    @EnvironmentObject var library: Library
    @State private var picker=false
    @State private var didTestLaunch = false
    @ObservedObject private var settingsMenu = SettingsMenu.shared
    @ObservedObject private var storage = GameStorage.shared
    private var entries: [LauncherItem] {
        var rows = library.installed.map { game in
            LauncherItem(game.id, "Play " + game.title, playable: true) { library.play(game) }
                .picture(from: library.library.appendingPathComponent(game.id))
        }
        // Apple TV has no Files app or folder picker; its disc import is still to come.
        #if !os(tvOS)
        rows.append(LauncherItem("import", "Import disc folder", detail: "Choose a folder with the CUE and all its BIN tracks.", icon: "folder.badge.plus") { picker = true })
        #endif
        #if os(iOS)
        rows += library.localDiscFolders.map { folder in
            LauncherItem(folder.path, "Import " + folder.lastPathComponent, icon: "folder") { library.importDisc(folder) }
        }
        #endif
        // Picture settings, performance stats and touch controls; the game menu shows the same list.
        rows += LauncherItem.settings(title: nil, inGame: false)
        if let row = LauncherItem.syncSavesFolder { rows.append(row) }  // saves on other devices
        // Each disc's size and a Delete button (asks first; memory cards stay).
        rows += storage.rows(for: library.storedGames, freeSpaceAt: library.library) { _ in library.refresh() }
        rows += library.catalog.map { LauncherItem("module-" + $0.id, $0.title, detail: $0.boot, icon: "cpu", group: "System") }
        return rows
    }
    var body: some View {
        if let revision=library.playing {
            GameScreen(game:revision)
            #if os(macOS)
                .background(MacKeyboard(library:library))
            #endif
        }
        else {
            ConsoleLauncher(.ps1, items: entries, message: library.message, progress: library.progress,
                            busy: picker || library.progress != nil || library.launching)
            #if os(iOS)
            .onAppear { library.discoverFileSharingFolders() }
            .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in library.discoverFileSharingFolders() }
            #endif
            #if os(iOS)
            .sheet(isPresented:$picker) {
                DiscFolderPicker { url in
                    picker=false
                    if let url {library.importDisc(url)}
                }
            }
            #elseif os(macOS)
            .fileImporter(isPresented:$picker,allowedContentTypes:[.folder]) { result in
                switch result {
                case .success(let url):library.importDisc(url)
                case .failure(let e):if (e as NSError).code != NSUserCancelledError {library.message=e.localizedDescription}
                }
            }
            #endif
            .onAppear {
                if !didTestLaunch, let id=ProcessInfo.processInfo.environment["PS1_TEST_LAUNCH"],
                   let game=library.installed.first(where: {$0.id==id}) {
                    didTestLaunch = true
                    library.play(game)
                }
            }
        }
    }
}
#if os(iOS)
import UIKit

struct DiscFolderPicker: UIViewControllerRepresentable {
    let selected:(URL?)->Void
    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        let selected:(URL?)->Void
        init(_ selected:@escaping (URL?)->Void) {self.selected=selected}
        func documentPicker(_ controller:UIDocumentPickerViewController,didPickDocumentsAt urls:[URL]) {selected(urls.first)}
        func documentPickerWasCancelled(_ controller:UIDocumentPickerViewController) {selected(nil)}
    }
    func makeCoordinator()->Coordinator {Coordinator(selected)}
    func makeUIViewController(context:Context)->UIDocumentPickerViewController {
        let picker=UIDocumentPickerViewController(forOpeningContentTypes:[.folder],asCopy:false)
        picker.directoryURL=FileManager.default.urls(for:.documentDirectory,in:.userDomainMask).first
        picker.delegate=context.coordinator
        return picker
    }
    func updateUIViewController(_ controller:UIDocumentPickerViewController,context:Context) {}
}
#endif

#if os(macOS)
import AppKit

private struct MacKeyboard: NSViewRepresentable {
    let library:Library
    final class Events:NSView {
        weak var library:Library?
        var monitor:Any?
        let buttons:[UInt16:Int]=[123:6,124:7,125:5,126:4,6:1,7:0,8:8,9:9,36:3,49:2,12:10,13:11,0:12,1:13]
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let monitor {NSEvent.removeMonitor(monitor);self.monitor=nil}
            guard window != nil else {return}
            monitor=NSEvent.addLocalMonitorForEvents(matching:[.keyDown,.keyUp]) { [weak self] event in
                guard let self, event.window===self.window,let bit=self.buttons[event.keyCode],
                      event.modifierFlags.intersection([.command,.control,.option]).isEmpty else {return event}
                self.library?.setPad(bit,event.type == .keyDown)
                return nil
            }
        }
        deinit {if let monitor {NSEvent.removeMonitor(monitor)}}
    }
    func makeNSView(context:Context)->Events {let view=Events();view.library=library;return view}
    func updateNSView(_ view:Events,context:Context) {}
}
#endif
