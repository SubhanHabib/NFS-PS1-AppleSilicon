import SwiftUI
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
    @AppStorage("temporalUpscaling") private var temporalEnabled = false
    @State private var temporalFailed = false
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
        #if canImport(MetalFX)
        if temporalEnabled && TemporalUpscaler.supported && !temporalFailed {
            TemporalDisplay(frame: frame) {
                temporalFailed = true
                library.setEnhancedVideo(false)
            }
        } else { originalPixels(frame) }
        #else
        originalPixels(frame)
        #endif
    }

    @ViewBuilder private func originalPixels(_ frame: VideoFrame) -> some View {
        if let image = frame.image {
            Image(decorative: image, scale: 1).interpolation(.none).resizable()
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
        .alert(game.title, isPresented: $menuOpen) {
            Button("Return to game", role: .cancel) {}
            if TemporalUpscaler.supported {
                Button(temporalEnabled && !temporalFailed ? "Use original pixels" : "Enable MetalFX Temporal (2×)") {
                    temporalEnabled = !temporalEnabled || temporalFailed
                    temporalFailed = false
                    library.setEnhancedVideo(temporalEnabled)
                }
            }
            Button("Library") { library.stop() }
        } message: {
            if temporalFailed || !TemporalUpscaler.supported {
                Text("MetalFX Temporal is unavailable. Using original pixels.")
            }
        }
    }
}
