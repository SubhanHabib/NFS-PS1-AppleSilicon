import SwiftUI
import RecompLauncherUI
import RecompGamepadUI
import RecompGamepadCore
import GameController

#if os(iOS)
import UIKit

final class TabletPlayOrientation: NSObject, UIApplicationDelegate {
    static var allowed: UIInterfaceOrientationMask = .all

    func application(_ application: UIApplication, supportedInterfaceOrientationsFor window: UIWindow?) -> UIInterfaceOrientationMask {
        Self.allowed
    }

    static func set(_ mask: UIInterfaceOrientationMask, preferred: UIInterfaceOrientationMask, in scene: UIWindowScene) {
        allowed = mask
        scene.keyWindow?.rootViewController?.setNeedsUpdateOfSupportedInterfaceOrientations()
        scene.requestGeometryUpdate(.iOS(interfaceOrientations: preferred))
    }
}
#endif

struct GameScreen: View {
    @EnvironmentObject private var library: Library
    @Environment(\.scenePhase) private var phase
    @AppStorage(DisplaySettings.render) private var renderScale = DisplaySettings.defaultRender
    @AppStorage(DisplaySettings.metalFX) private var metalFX = "off"
    @AppStorage(DisplaySettings.output) private var outputScale = 0
    @AppStorage(PerformanceStats.settingKey) private var showStats = false
    // NFS_PERF_STATS=1 (tests): show the stats without changing the saved setting.
    private static let forceStats = ProcessInfo.processInfo.environment["NFS_PERF_STATS"] == "1"
    @ObservedObject private var settingsMenu = SettingsMenu.shared
    @State private var upscaleFailed = false
    @State private var menuOpen = false
    @State private var hasController = false
    #if os(iOS)
    @State private var originalOrientation: UIInterfaceOrientation = .unknown
    @State private var gameScene: UIWindowScene?
    #endif
    let game: Revision

    private func updateController() {
        hasController = PhonePad.controllers().contains { $0.extendedGamepad != nil }
    }

    private static let touchPadOverride = ProcessInfo.processInfo.environment["TOUCH_PAD"]

    private var menuOnly: Bool {
        switch Self.touchPadOverride {
        case "0": return true
        case "1": return false
        default:
            #if targetEnvironment(simulator)
            // Simulator can publish a synthetic gamepad even with no user device.
            return false
            #else
            return hasController
            #endif
        }
    }

    @ViewBuilder private func gameDisplay(_ frame: VideoFrame) -> some View {
        GameDisplay(mode: upscaleFailed ? .sharp : DisplaySettings.mode(metalFX: metalFX, output: outputScale)) {
            upscaleFailed = true
            library.setEnhancedVideo(renderScale == 2)
        }
    }

    @ViewBuilder private var picture: some View {
        if let frame = library.picture {
            gameDisplay(frame)
                .aspectRatio(4.0/3.0, contentMode: .fit)
                .accessibilityLabel("Game display")
        }
    }

    var body: some View {
        GameControllerSurface {
            picture
        } controls: { separate in
            TouchController(separatePanel: separate,
                            menuOnly: separate ? Self.touchPadOverride == "0" : menuOnly,
                            inactive: menuOpen || phase != .active,
                            title: game.id,
                            // Digital-pad titles have no sticks.
                            sticks: ps_module_dualshock(game.id) != 0,
                            onInput: library.setTouchPad) { menuOpen = true }
        }
        #if os(iOS)
        .statusBarHidden()
        .persistentSystemOverlays(.hidden)
        #endif
        .onAppear {
            PhonePad.title = game.id
            updateController()
            #if os(iOS)
            if UIDevice.current.userInterfaceIdiom == .pad,
               let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene })
                .first(where: { $0.keyWindow != nil }) {
                gameScene = scene
                originalOrientation = scene.interfaceOrientation
                TabletPlayOrientation.set(.landscape, preferred: .landscape, in: scene)
            }
            #endif
        }
        .onDisappear {
            PhonePad.title = nil
            library.setMenuOpen(false)
            #if os(iOS)
            if let scene = gameScene {
                let preferred: UIInterfaceOrientationMask = originalOrientation == .unknown ? .all :
                    UIInterfaceOrientationMask(rawValue: 1 << originalOrientation.rawValue)
                TabletPlayOrientation.set(.all, preferred: preferred, in: scene)
            }
            #endif
        }
        .onReceive(NotificationCenter.default.publisher(for: .GCControllerDidConnect)) { _ in updateController() }
        .onReceive(NotificationCenter.default.publisher(for: .GCControllerDidDisconnect)) { _ in updateController() }
        .onChange(of: menuOpen) { library.setMenuOpen($0) }
        // A picture setting changed in the game menu: apply it now.
        .onReceive(NotificationCenter.default.publisher(for: .RGPGameSettingsDidChange)) { note in
            let key = note.userInfo?[RGPGameSettingKeyInfo] as? String
            if key == DisplaySettings.render || key == DisplaySettings.metalFX { applyVideo() }
        }
        .overlay {
            if showStats || Self.forceStats { PerformanceStats().allowsHitTesting(false) }
        }
        .overlay {
            if menuOpen {
                ConsoleLauncher(.ps1, title: game.title, items: menuItems,
                                message: upscaleFailed ? "MetalFX stopped working. Using original pixels." : "", menu: true)
            }
        }
    }

    // Read the saved values, not @AppStorage, which may not have caught up yet.
    private func applyVideo() {
        upscaleFailed = false
        let settings = GameSettings.shared
        let render = settings.value(forKey: DisplaySettings.render, title: nil) as? Int ?? DisplaySettings.defaultRender
        let upscaler = settings.value(forKey: DisplaySettings.metalFX, title: nil) as? String ?? "off"
        library.setEnhancedVideo(DisplaySettings.enhanced(render: render, metalFX: upscaler))
    }
    // Return, the shared settings list (the same rows as the launcher's settings), then Quit.
    private var menuItems: [LauncherItem] {
        [.returnToGame { menuOpen = false }]
            + LauncherItem.settings(title: game.id, inGame: true)
            + [.quitGame { menuOpen = false; library.stop() }]
    }
}
