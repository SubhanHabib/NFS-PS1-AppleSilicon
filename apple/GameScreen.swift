import SwiftUI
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

private struct TouchSurface {
    let library: Library
    let menuOnly: Bool
    let separatePanel: Bool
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
        pad.separatePanel = separatePanel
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

    private func controls(separate: Bool) -> some View {
        TouchSurface(library: library, menuOnly: separate ? Self.touchPadOverride == "0" : menuOnly,
                     separatePanel: separate, inactive: menuOpen || phase != .active) { menuOpen = true }
    }

    #if os(iOS)
    private func split(in proxy: GeometryProxy) -> (top: CGFloat, bottom: CGFloat)? {
        let size = proxy.size
        if #available(iOS 27.1, *) {
            let bounds = CGRect(origin: .zero, size: size)
            for division in proxy.reservedRegions(kind: .division) {
                let hinge = division.frame.intersection(bounds)
                if !hinge.isNull, hinge.width > hinge.height, hinge.minY > 0, hinge.maxY < size.height {
                    return (hinge.minY, hinge.maxY)
                }
            }
        }
        guard size.height > size.width else { return nil }
        return (size.height / 2, size.height / 2)
    }
    #endif

    var body: some View {
        #if os(iOS)
        let surface = GeometryReader { proxy in
            let panel = split(in: proxy)
            let size = proxy.size
            let top = panel?.top ?? size.height
            let bottom = panel?.bottom ?? 0
            ZStack(alignment: .topLeading) {
                Color.black
                picture
                    .frame(width: size.width, height: top)
                ZStack {
                    if panel != nil { Color(white: 0.065) }
                    controls(separate: panel != nil)
                }
                .frame(width: size.width, height: max(0, size.height - bottom))
                .offset(y: bottom)
            }
        }
        .ignoresSafeArea()
        .statusBarHidden()
        .persistentSystemOverlays(.hidden)
        #else
        let surface = ZStack { Color.black; picture; controls(separate: false) }
        #endif
        surface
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
