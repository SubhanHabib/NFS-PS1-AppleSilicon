import SwiftUI
import GameController

#if os(iOS)
import UIKit

final class PlayOrientation: NSObject, UIApplicationDelegate {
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

private struct TouchSurface {
    let library: Library
    let menuOnly: Bool
    let inactive: Bool
    let openMenu: () -> Void

    private func makePad() -> PS1TouchPad {
        let pad = PS1TouchPad(frame: .zero)
        pad.onInput = { [weak library] buttons, lx, ly, rx, ry in
            library?.setTouchPad(buttons, lx, ly, rx, ry)
        }
        return pad
    }

    private func update(_ pad: PS1TouchPad) {
        pad.onMenu = openMenu
        pad.menuOnly = menuOnly
        if pad.isHidden != inactive {
            pad.resetTouches()
            pad.isHidden = inactive
        }
    }
}

#if os(iOS)
extension TouchSurface: UIViewRepresentable {
    func makeUIView(context: Context) -> PS1TouchPad { makePad() }
    func updateUIView(_ pad: PS1TouchPad, context: Context) { update(pad) }
}
#else
extension TouchSurface: NSViewRepresentable {
    func makeNSView(context: Context) -> PS1TouchPad { makePad() }
    func updateNSView(_ pad: PS1TouchPad, context: Context) { update(pad) }
}
#endif

struct GameScreen: View {
    @EnvironmentObject private var library: Library
    @Environment(\.scenePhase) private var phase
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

    var body: some View {
        ZStack {
            Color.black
            if let picture = library.picture {
                Image(decorative: picture, scale: 1)
                    .interpolation(.none).resizable().aspectRatio(4.0/3.0, contentMode: .fit)
                    .accessibilityLabel("Game display")
            }
            TouchSurface(library: library, menuOnly: menuOnly, inactive: menuOpen || phase != .active) {
                menuOpen = true
            }
        }
        .ignoresSafeArea()
        #if os(iOS)
        .statusBarHidden()
        .persistentSystemOverlays(.hidden)
        #endif
        .onAppear {
            updateController()
            #if os(iOS)
            if let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene })
                .first(where: { $0.keyWindow != nil }) {
                gameScene = scene
                originalOrientation = scene.interfaceOrientation
                PlayOrientation.set(.landscape, preferred: .landscape, in: scene)
            }
            #endif
        }
        .onDisappear {
            library.setMenuOpen(false)
            #if os(iOS)
            if let scene = gameScene {
                let preferred: UIInterfaceOrientationMask = originalOrientation == .unknown ? .all :
                    UIInterfaceOrientationMask(rawValue: 1 << originalOrientation.rawValue)
                PlayOrientation.set(.all, preferred: preferred, in: scene)
            }
            #endif
        }
        .onReceive(NotificationCenter.default.publisher(for: .GCControllerDidConnect)) { _ in updateController() }
        .onReceive(NotificationCenter.default.publisher(for: .GCControllerDidDisconnect)) { _ in updateController() }
        .onChange(of: menuOpen) { library.setMenuOpen($0) }
        .alert(game.title, isPresented: $menuOpen) {
            Button("Return to game", role: .cancel) {}
            Button("Library") { library.stop() }
        }
    }
}
