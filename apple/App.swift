import SwiftUI
import UniformTypeIdentifiers

@main
struct PS1Launcher: App {
    @StateObject var library=Library()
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
    #if targetEnvironment(simulator)
    @State private var didTestLaunch = false
    #endif
    var body: some View {
        if let revision=library.playing {
            GameScreen(game:revision)
            #if os(macOS)
                .background(MacKeyboard(library:library))
            #endif
        }
        else {
            NavigationStack {
                List {
                    Section("On this device") {
                        if library.installed.isEmpty { Text("Your disc library is empty.").foregroundStyle(.secondary) }
                        ForEach(library.installed) { game in
                            Button { library.play(game) } label: {
                                HStack {Text(game.title); Spacer(); Image(systemName:"play.fill")}
                            }.accessibilityLabel("Play "+game.title)
                        }
                    }
                    Section {
                        Button {picker=true} label: {Label("Import disc folder",systemImage:"folder.badge.plus")}
                        if let progress=library.progress {ProgressView(value:progress)}
                        if !library.message.isEmpty { Text(library.message).font(.callout) }
                    } footer: {Text("Choose the folder containing one CUE sheet and all its BIN tracks.")}
                    #if os(iOS)
                    if !library.localDiscFolders.isEmpty {
                        Section("Disc folders in Files › NFS PS1") {
                            ForEach(library.localDiscFolders,id:\.self) {folder in
                                Button("Import "+folder.lastPathComponent) {library.importDisc(folder)}
                            }
                        }
                    }
                    #endif
                    Section("Native modules in this build") {
                        ForEach(library.catalog) {v in VStack(alignment:.leading,spacing:3) {
                            Text(v.title);Text(v.boot).font(.caption.monospaced()).foregroundStyle(.secondary)
                        }}
                    }
                }
                .disabled(library.progress != nil || library.launching)
                .navigationTitle("PS1 Disc Library")
                #if os(iOS)
                .onAppear {library.discoverFileSharingFolders()}
                .onReceive(NotificationCenter.default.publisher(for:UIApplication.didBecomeActiveNotification)) {_ in library.discoverFileSharingFolders()}
                #endif
            }
            #if os(iOS)
            .sheet(isPresented:$picker) {
                DiscFolderPicker { url in
                    picker=false
                    if let url {library.importDisc(url)}
                }
            }
            #else
            .fileImporter(isPresented:$picker,allowedContentTypes:[.folder]) { result in
                switch result {
                case .success(let url):library.importDisc(url)
                case .failure(let e):if (e as NSError).code != NSUserCancelledError {library.message=e.localizedDescription}
                }
            }
            #endif
            #if targetEnvironment(simulator)
            .onAppear {
                if !didTestLaunch, let id=ProcessInfo.processInfo.environment["PS1_TEST_LAUNCH"],
                   let game=library.installed.first(where: {$0.id==id}) {
                    didTestLaunch = true
                    library.play(game)
                }
            }
            #endif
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
