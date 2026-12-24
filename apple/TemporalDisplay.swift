import SwiftUI
import MetalKit
import QuartzCore
import PSTouchUI

// The game display. A Metal view that refreshes at 60 Hz on its own clock and shows the
// newest frame the game thread left in FrameMailbox. SwiftUI never redraws per frame.
// Original pixels use a sharp-bilinear shader. MetalFX Spatial or Temporal is optional.

enum DisplayMode: Equatable {
    case sharp
    case spatial(scale: Int)   // output = scale x the native picture; 0 = the screen size
    case temporal
}

// Picture settings, chosen in the game menu. Saved between launches.
enum DisplaySettings {
    static let render = "ps1RenderScale", metalFX = "ps1MetalFX", output = "ps1Output"
    // Who draws the game: "metal" (the GPU) or "software" (the CPU, NEON). Read when a game starts.
    static let drawing = "ps1Drawing", defaultDrawing = "metal"
    static var metalDrawing: Bool { (UserDefaults.standard.string(forKey: drawing) ?? defaultDrawing) != "software" }
    // 2x is the default. Build 8 moves saved 1x to 2x once. A later 1x choice is kept.
    static let defaultRender = 2
    static let renderMigration = "ps1RenderDefault2"

    // Older builds had one switch for MetalFX Temporal. Test runs can set the keys by env.
    static func prepare() {
        let d = UserDefaults.standard, env = ProcessInfo.processInfo.environment
        if d.object(forKey: "temporalUpscaling") != nil {
            if d.bool(forKey: "temporalUpscaling"), d.string(forKey: metalFX) == nil {
                d.set("temporal", forKey: metalFX)
            }
            d.removeObject(forKey: "temporalUpscaling")
        }
        if !d.bool(forKey: renderMigration) {
            d.set(defaultRender, forKey: render)
            d.set(true, forKey: renderMigration)
        }
        if let v = env["PS1_RENDER"].flatMap(Int.init) { d.set(min(max(v, 1), 4), forKey: render) }
        if let v = env["PS1_METALFX"] { d.set(v, forKey: metalFX) }
        if let v = env["PS1_OUTPUT"].flatMap(Int.init) { d.set(v, forKey: output) }
        if let v = env["NFS_PS1_GPU"], v == "metal" || v == "neon" { d.set(v == "metal" ? "metal" : "software", forKey: drawing) }
    }
    // The scale the 3D is drawn at. MetalFX Temporal always works from a 2x picture.
    static func scale(render: Int, metalFX: String) -> Int {
        metalFX == "temporal" && TemporalUpscaler.supported ? 2 : min(max(render, 1), 4)
    }
    static var scale: Int {
        let d = UserDefaults.standard
        return scale(render: d.object(forKey: render) == nil ? defaultRender : d.integer(forKey: render), metalFX: d.string(forKey: metalFX) ?? "off")
    }
    static func mode(metalFX: String, output: Int) -> DisplayMode {
        switch metalFX {
        case "temporal" where TemporalUpscaler.supported: return .temporal
        case "spatial" where SpatialUpscaler.supported: return .spatial(scale: output)
        default: return .sharp
        }
    }
}

struct GameDisplay {
    let mode: DisplayMode
    let onFailure: () -> Void

    private func makeDisplay() -> GameMetalView {
        let view = GameMetalView(frame: .zero, device: MTLCreateSystemDefaultDevice())
        view.isPaused = false
        view.enableSetNeedsDisplay = false
        view.preferredFramesPerSecond = 60
        view.colorPixelFormat = .bgra8Unorm_srgb
        view.framebufferOnly = true
        view.delegate = view
        return view
    }
    private func update(_ view: GameMetalView) {
        view.onFailure = onFailure
        view.mode = mode
    }
}

#if os(iOS) || os(tvOS)
extension GameDisplay: UIViewRepresentable {
    func makeUIView(context: Context) -> GameMetalView { makeDisplay() }
    func updateUIView(_ view: GameMetalView, context: Context) { update(view) }
}
#else
extension GameDisplay: NSViewRepresentable {
    func makeNSView(context: Context) -> GameMetalView { makeDisplay() }
    func updateNSView(_ view: GameMetalView, context: Context) { update(view) }
}
#endif

final class GameMetalView: MTKView, MTKViewDelegate {
    var onFailure: (() -> Void)?
    var mode = DisplayMode.sharp {
        didSet { if mode != oldValue { shownSerial = nil } }
    }
    private lazy var queue = device?.makeCommandQueue()
    private lazy var shaders = device?.makeDefaultLibrary()
    private var temporalPipeline: MTLRenderPipelineState?
    private var sharpPipeline: MTLRenderPipelineState?
    #if canImport(MetalFX)
    private var upscaler: TemporalUpscaler?
    private var spatial: SpatialUpscaler?
    #endif
    // The upscaler reuses its textures, so it keeps one frame in flight. Original pixels keep three.
    private let temporalGate = DispatchSemaphore(value: 1)
    private let sharpGate = DispatchSemaphore(value: 3)
    private var sharpTextures: [MTLTexture?] = [nil, nil, nil]
    private var sharpSlot = 0
    private var shownSerial: UInt64?
    private var statsSizes = SIMD4<Int>(repeating: 0)   // picture and screen size in the stats detail line
    private var statsMode: DisplayMode?
    private var failed = false

    private func fallback() {
        guard !failed else { return }
        failed = true
        DispatchQueue.main.async { [weak self] in
            self?.failed = false
            self?.mode = .sharp
            self?.onFailure?()
        }
    }
    private func pipeline(_ fragment: String) throws -> MTLRenderPipelineState {
        guard let device, let shaders else { throw DisplayError() }
        let d = MTLRenderPipelineDescriptor()
        d.vertexFunction = shaders.makeFunction(name: "screenVertex")
        d.fragmentFunction = shaders.makeFunction(name: fragment)
        d.colorAttachments[0].pixelFormat = colorPixelFormat
        return try device.makeRenderPipelineState(descriptor: d)
    }
    struct DisplayError: Error {}

    func draw(in view: MTKView) {
        let mailbox = FrameMailbox.shared
        mailbox.noteRefresh(CACurrentMediaTime())
        guard !failed, let frame = mailbox.latest(), drawableSize.width > 0, drawableSize.height > 0 else { return }
        // Nothing new: leave the last image on screen.
        guard frame.serial != shownSerial else { mailbox.noteRepeat(); return }
        // MetalFX reuses its textures, so it keeps one frame in flight.
        let upscaled = mode != .sharp
        let gate = upscaled ? temporalGate : sharpGate
        guard gate.wait(timeout: .now()) == .success else { mailbox.noteBusy(); return }
        var submitted = false
        defer { if !submitted { gate.signal() } }
        guard let device, let queue, let command = queue.makeCommandBuffer() else { fallback(); return }
        guard let drawable = currentDrawable, let pass = currentRenderPassDescriptor else { return }
        do {
            let source: MTLTexture
            let pipelineState: MTLRenderPipelineState
            var scale = SIMD2<Float>(1, 1)
            #if canImport(MetalFX)
            if mode == .temporal {
                if temporalPipeline == nil { temporalPipeline = try pipeline("screenColor") }
                if upscaler?.fits(frame) != true { upscaler = try TemporalUpscaler(device: device, library: shaders!, frame: frame) }
                guard let upscaler, let p = temporalPipeline else { throw DisplayError() }
                try upscaler.encode(frame, on: command, time: CACurrentMediaTime())
                source = upscaler.output; pipelineState = p
            } else if case .spatial(let factor) = mode, let size = spatialSize(frame, scale: factor) {
                if temporalPipeline == nil { temporalPipeline = try pipeline("screenColor") }
                if spatial?.fits(frame, width: size.0, height: size.1) != true {
                    spatial = try SpatialUpscaler(device: device, frame: frame, width: size.0, height: size.1)
                }
                guard let spatial, let p = temporalPipeline else { throw DisplayError() }
                spatial.encode(frame, on: command)
                source = spatial.output; pipelineState = p
            } else {
                (source, pipelineState, scale) = try sharp(frame)
            }
            #else
            (source, pipelineState, scale) = try sharp(frame)
            #endif
            guard let encoder = command.makeRenderCommandEncoder(descriptor: pass) else { throw DisplayError() }
            encoder.setRenderPipelineState(pipelineState)
            encoder.setFragmentTexture(source, index: 0)
            encoder.setFragmentBytes(&scale, length: MemoryLayout<SIMD2<Float>>.size, index: 0)
            encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
            encoder.endEncoding()
            PerformanceStats.countWhenShown(drawable)
            command.present(drawable)
            command.addCompletedHandler { [weak self] result in
                gate.signal()
                PerformanceStats.gpuTime(result.gpuEndTime - result.gpuStartTime)
                if result.status == .error, upscaled { self?.fallback() }
            }
            updateStatsDetail(frame)
            submitted = true
            command.commit()
            mailbox.noteShown(frame.serial)
            shownSerial = frame.serial
        } catch {
            if upscaled { fallback() }
        }
    }

    private func sharp(_ frame: VideoFrame) throws -> (MTLTexture, MTLRenderPipelineState, SIMD2<Float>) {
        guard let device else { throw DisplayError() }
        if sharpPipeline == nil { sharpPipeline = try pipeline("screenSharp") }
        sharpSlot = (sharpSlot + 1) % 3
        var texture = sharpTextures[sharpSlot]
        if texture?.width != frame.width || texture?.height != frame.height {
            let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm_srgb, width: frame.width,
                                                             height: frame.height, mipmapped: false)
            d.usage = .shaderRead
            #if os(macOS)
            d.storageMode = .managed
            #else
            d.storageMode = .shared
            #endif
            texture = device.makeTexture(descriptor: d)
            sharpTextures[sharpSlot] = texture
        }
        guard let texture, let p = sharpPipeline else { throw DisplayError() }
        frame.pixels.withUnsafeBytes { raw in
            texture.replace(region: MTLRegionMake2D(0, 0, frame.width, frame.height), mipmapLevel: 0,
                            withBytes: raw.baseAddress!, bytesPerRow: frame.width * 4)
        }
        let scale = SIMD2<Float>(Float(drawableSize.width) / Float(frame.width),
                                 Float(drawableSize.height) / Float(frame.height))
        return (texture, p, scale)
    }
    // Output size for MetalFX Spatial, shaped like the screen. Nil when there is nothing to upscale.
    private func spatialSize(_ frame: VideoFrame, scale: Int) -> (Int, Int)? {
        let screenW = Int(drawableSize.width), screenH = Int(drawableSize.height)
        guard screenW > 0, screenH > 0 else { return nil }
        let native = frame.height / max(frame.grid, 1)
        let height = scale > 0 ? min(screenH, native * scale) : screenH
        let width = height * screenW / screenH
        if height <= frame.height || width <= frame.width { return nil }
        return (width, height)
    }
    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) { shownSerial = nil }

    // Stats detail line: game picture size, screen size and upscaler. Set only on a change.
    private func updateStatsDetail(_ frame: VideoFrame) {
        let sizes = SIMD4(frame.width, frame.height, Int(drawableSize.width), Int(drawableSize.height))
        guard sizes != statsSizes || mode != statsMode else { return }
        statsSizes = sizes; statsMode = mode
        let name: String
        switch mode { case .sharp: name = "Sharp pixels"; case .spatial: name = "MetalFX Spatial"; case .temporal: name = "MetalFX Temporal" }
        PerformanceStats.setDetail("\(sizes.x)×\(sizes.y) → \(sizes.z)×\(sizes.w) · \(name)")
    }
}
