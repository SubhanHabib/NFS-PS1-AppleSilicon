import SwiftUI
import RecompLauncherUI
import RecompGamepadUI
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
    @ObservedObject private var touchLayouts = TouchLayouts.shared
    @State private var upscaleFailed = false
    @State private var menuOpen = false
    @State private var hasController = false
    #if os(iOS)
    @State private var originalOrientation: UIInterfaceOrientation = .unknown
    @State private var gameScene: UIWindowScene?
    #endif
    let game: Revision

    private func updateController() {
        hasController = GCController.controllers().contains { $0.extendedGamepad != nil }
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
                            layout: touchLayouts.layout(for: game.id), title: game.id,
                            // Digital-pad titles have no sticks.
                            sticks: ps_module_dualshock(game.id) != 0,
                            onInput: library.setTouchPad) { menuOpen = true }
        }
        #if os(iOS)
        .statusBarHidden()
        .persistentSystemOverlays(.hidden)
        #endif
        .onAppear {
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

    // Picture settings. Each tap moves to the next choice. The menu stays open so you can see it.
    private func applyVideo() {
        upscaleFailed = false
        library.setEnhancedVideo(DisplaySettings.enhanced(render: renderScale, metalFX: metalFX))
    }
    private var metalFXChoices: [String] {
        ["off"] + (SpatialUpscaler.supported ? ["spatial"] : []) + (TemporalUpscaler.supported ? ["temporal"] : [])
    }
    private var metalFXName: String {
        switch metalFX { case "spatial": return "Spatial"; case "temporal": return "Temporal"; default: return "Off" }
    }
    private var outputName: String {
        switch outputScale { case 2: return "2× (480p)"; case 3: return "3× (720p)"; case 4: return "4× (960p)"; default: return "Full screen" }
    }

    private var menuItems: [LauncherItem] {
        var rows = [LauncherItem("resume", "Return to game", icon: "play.fill") { menuOpen = false }]
        let temporal = metalFX == "temporal"
        rows.append(LauncherItem("render", renderScale == 2 || temporal ? "Render: 2× (sharper 3D)" : "Render: 1× (original)",
                                 icon: "square.resize") {
            renderScale = renderScale == 2 || temporal ? 1 : 2
            // Temporal needs 2×. Going to 1× switches to Spatial.
            if renderScale == 1, temporal { metalFX = SpatialUpscaler.supported ? "spatial" : "off" }
            applyVideo()
        })
        if metalFXChoices.count > 1 {
            rows.append(LauncherItem("metalfx", "MetalFX: " + metalFXName, icon: "wand.and.stars") {
                let list = metalFXChoices
                metalFX = list[((list.firstIndex(of: metalFX) ?? 0) + 1) % list.count]
                applyVideo()
            })
        }
        if metalFX == "spatial", SpatialUpscaler.supported {
            rows.append(LauncherItem("output", "Output: " + outputName, icon: "display") {
                let list = [0, 2, 3, 4]
                outputScale = list[((list.firstIndex(of: outputScale) ?? 0) + 1) % list.count]
            })
        }
        rows.append(LauncherItem("stats", "Performance stats: " + (showStats ? "On" : "Off"), icon: "chart.bar.xaxis") {
            showStats.toggle()
        })
        rows.append(LauncherItem("touch", "Touch controls: " + touchLayouts.detail(for: game.id), icon: "gamecontroller") {
            touchLayouts.cycle(title: game.id)
        })
        rows.append(LauncherItem("library", "Library", icon: "rectangle.stack") { menuOpen = false; library.stop() })
        return rows
    }
}
