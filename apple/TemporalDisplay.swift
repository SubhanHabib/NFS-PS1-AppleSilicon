#if canImport(MetalFX)
import SwiftUI
import MetalKit
import QuartzCore

struct TemporalDisplay {
    let frame: VideoFrame
    let onFailure: () -> Void

    private func makeDisplay() -> GameMetalView {
        let view = GameMetalView(frame: .zero, device: MTLCreateSystemDefaultDevice())
        view.isPaused = true
        view.enableSetNeedsDisplay = true
        view.colorPixelFormat = .bgra8Unorm_srgb
        view.delegate = view
        return view
    }
    private func update(_ view: GameMetalView) {
        view.onFailure = onFailure
        view.picture = frame
        #if os(iOS)
        view.setNeedsDisplay()
        #else
        view.needsDisplay = true
        #endif
    }
}

#if os(iOS)
extension TemporalDisplay: UIViewRepresentable {
    func makeUIView(context: Context) -> GameMetalView { makeDisplay() }
    func updateUIView(_ view: GameMetalView, context: Context) { update(view) }
}
#else
extension TemporalDisplay: NSViewRepresentable {
    func makeNSView(context: Context) -> GameMetalView { makeDisplay() }
    func updateNSView(_ view: GameMetalView, context: Context) { update(view) }
}
#endif

final class GameMetalView: MTKView, MTKViewDelegate {
    var picture: VideoFrame?
    var onFailure: (() -> Void)?
    private lazy var queue = device?.makeCommandQueue()
    private lazy var shaders = device?.makeDefaultLibrary()
    private var presentPipeline: MTLRenderPipelineState?
    private var upscaler: TemporalUpscaler?
    private let available = DispatchSemaphore(value: 1)
    private var failed = false

    private func fallback() {
        guard !failed else { return }
        failed = true
        DispatchQueue.main.async { [weak self] in self?.onFailure?() }
    }
    func draw(in view: MTKView) {
        guard !failed, let frame = picture, drawableSize.width > 0, drawableSize.height > 0 else { return }
        guard available.wait(timeout:.now()) == .success else { return }
        var submitted = false
        defer { if !submitted { available.signal() } }
        guard let device, let shaders, let queue, let command = queue.makeCommandBuffer() else { fallback(); return }
        guard let drawable = currentDrawable, let pass = currentRenderPassDescriptor else { return }
        do {
            if presentPipeline == nil {
                let d = MTLRenderPipelineDescriptor()
                d.vertexFunction = shaders.makeFunction(name:"screenVertex")
                d.fragmentFunction = shaders.makeFunction(name:"screenColor")
                d.colorAttachments[0].pixelFormat = colorPixelFormat
                presentPipeline = try device.makeRenderPipelineState(descriptor:d)
            }
            if upscaler?.fits(frame) != true { upscaler = try TemporalUpscaler(device:device,library:shaders,frame:frame) }
            guard let upscaler, let pipeline = presentPipeline else { throw UpscaleError.unavailable }
            try upscaler.encode(frame,on:command,time:CACurrentMediaTime())
            guard let encoder = command.makeRenderCommandEncoder(descriptor:pass) else { throw UpscaleError.unavailable }
            encoder.setRenderPipelineState(pipeline); encoder.setFragmentTexture(upscaler.output,index:0)
            encoder.drawPrimitives(type:.triangle,vertexStart:0,vertexCount:3); encoder.endEncoding()
            command.present(drawable)
            let gate = available
            command.addCompletedHandler { [weak self] result in
                gate.signal()
                DispatchQueue.main.async {
                    guard let self else { return }
                    if result.status == .error { self.fallback(); return }
                    if self.picture?.serial != frame.serial {
                        #if os(iOS)
                        self.setNeedsDisplay()
                        #else
                        self.needsDisplay = true
                        #endif
                    }
                }
            }
            submitted = true
            command.commit()
        } catch { fallback() }
    }
    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) { }
}
#endif
