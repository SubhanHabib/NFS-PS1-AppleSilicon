import Foundation
import Metal
#if canImport(MetalFX)
import MetalFX
import QuartzCore
import simd

enum UpscaleError: LocalizedError {
    case unavailable
    var errorDescription: String? { "MetalFX Temporal is unavailable for this display. Using original pixels." }
}

// One command buffer at a time owns the upload texture and the temporal history.
final class TemporalUpscaler {
    static let supported = MTLCreateSystemDefaultDevice().map { MTLFXTemporalScalerDescriptor.supportsDevice($0) } ?? false
    let width: Int, height: Int, grid: Int
    let scaler: MTLFXTemporalScaler
    let output: MTLTexture
    private let scanout, color, depth, tiles, motion, reactive, exposure: MTLTexture
    private let luma: [MTLTexture]
    private let prepare, match, resolve: MTLComputePipelineState
    private var slot = 0, phase = 0
    private var previousSerial: UInt64?
    private var previousTime: CFTimeInterval = 0
    private var previousThumbnail: [SIMD3<Float>] = []

    init(device: MTLDevice, library: MTLLibrary, frame: VideoFrame) throws {
        width = frame.width / frame.grid
        height = frame.height / frame.grid
        grid = frame.grid
        let d = MTLFXTemporalScalerDescriptor()
        d.inputWidth = width; d.inputHeight = height
        d.outputWidth = width * 2; d.outputHeight = height * 2
        d.colorTextureFormat = .rgba16Float
        d.motionTextureFormat = .rg16Float
        d.depthTextureFormat = .depth32Float
        d.outputTextureFormat = .rgba16Float
        if #available(iOS 17.4, macOS 14.4, *) {
            d.isReactiveMaskTextureEnabled = true
            d.reactiveMaskTextureFormat = .r8Unorm
        }
        guard let scaler = d.makeTemporalScaler(device: device) else { throw UpscaleError.unavailable }
        self.scaler = scaler
        func texture(_ format: MTLPixelFormat, _ w: Int, _ h: Int, _ usage: MTLTextureUsage,
                     _ storage: MTLStorageMode = .private) throws -> MTLTexture {
            let desc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: format, width: w, height: h, mipmapped: false)
            desc.storageMode = storage
            desc.usage = usage
            guard let t = device.makeTexture(descriptor: desc) else { throw UpscaleError.unavailable }
            return t
        }
        func pipeline(_ name: String) throws -> MTLComputePipelineState {
            guard let f = library.makeFunction(name: name) else { throw UpscaleError.unavailable }
            return try device.makeComputePipelineState(function: f)
        }
        prepare = try pipeline("preparePS1")
        match = try pipeline("matchTiles")
        resolve = try pipeline("resolveMotion")
        scanout = try texture(.bgra8Unorm_srgb,frame.width,frame.height,.shaderRead,.shared)
        color = try texture(d.colorTextureFormat,width,height,scaler.colorTextureUsage.union(.shaderWrite))
        depth = try texture(d.depthTextureFormat,width,height,scaler.depthTextureUsage.union(.renderTarget))
        motion = try texture(d.motionTextureFormat,width,height,scaler.motionTextureUsage.union(.shaderWrite))
        var maskUsage: MTLTextureUsage = .shaderWrite
        if #available(iOS 27, macOS 27, *) { maskUsage.formUnion(scaler.reactiveMaskTextureUsage) }
        else if #available(iOS 17.4, macOS 14.4, *) { maskUsage.formUnion(scaler.reactiveTextureUsage) }
        reactive = try texture(.r8Unorm,width,height,maskUsage)
        tiles = try texture(.rg16Float,(width+3)/4,(height+3)/4,[.shaderWrite,.shaderRead])
        luma = [try texture(.r16Float,width,height,[.shaderRead,.shaderWrite]),
                try texture(.r16Float,width,height,[.shaderRead,.shaderWrite])]
        output = try texture(d.outputTextureFormat,d.outputWidth,d.outputHeight,scaler.outputTextureUsage.union(.shaderRead))
        exposure = try texture(.r16Float,1,1,.shaderRead,.shared)
        var one = Float16(1)
        exposure.replace(region: MTLRegionMake2D(0,0,1,1), mipmapLevel: 0, withBytes: &one, bytesPerRow: 2)
        scaler.colorTexture = color; scaler.depthTexture = depth
        scaler.motionTexture = motion; scaler.outputTexture = output
        scaler.exposureTexture = exposure; scaler.preExposure = 1
        scaler.inputContentWidth = width; scaler.inputContentHeight = height
        scaler.motionVectorScaleX = 1; scaler.motionVectorScaleY = 1
        scaler.isDepthReversed = false
        if #available(iOS 17.4, macOS 14.4, *) { scaler.reactiveMaskTexture = reactive }
    }

    func fits(_ frame: VideoFrame) -> Bool {
        frame.grid == grid && frame.width == scanout.width && frame.height == scanout.height
    }

    // Fast pans can change most sampled pixels while preserving the overall color distribution.
    private static func isCut(from previous: [SIMD3<Float>], to current: [SIMD3<Float>]) -> Bool {
        guard previous.count == current.count else { return true }
        let changed = zip(previous,current).filter { simd_reduce_max(abs($0.0 - $0.1)) > 0.24 }.count
        guard changed > current.count * 2 / 3 else { return false }
        var histogram = [Int](repeating: 0, count: 24)
        for (a,b) in zip(previous,current) {
            for c in 0..<3 {
                histogram[c*8 + min(7,Int(a[c]*8))] += 1
                histogram[c*8 + min(7,Int(b[c]*8))] -= 1
            }
        }
        return histogram.reduce(0) { $0 + abs($1) } > current.count
    }

    // Call only while previous GPU work has completed. A repeated scanout reuses the existing result.
    func encode(_ frame: VideoFrame, on command: MTLCommandBuffer, time: CFTimeInterval) throws {
        guard frame.serial != previousSerial else { return }
        let thumbnail = frame.thumbnail()
        let cut = Self.isCut(from: previousThumbnail, to: thumbnail)
        let reset = previousSerial == nil || frame.serial < (previousSerial ?? 0) ||
            frame.serial - (previousSerial ?? 0) > 5 || time - previousTime > 0.25 || cut
        if reset { phase = 0 }
        if previousSerial == nil {
            // The PS1 presents a composited plane. Newly exposed pixels are identified by motion-match error.
            let clear = MTLRenderPassDescriptor()
            clear.depthAttachment.texture = depth
            clear.depthAttachment.loadAction = .clear; clear.depthAttachment.storeAction = .store
            clear.depthAttachment.clearDepth = 0.5
            guard let encoder = command.makeRenderCommandEncoder(descriptor: clear) else { throw UpscaleError.unavailable }
            encoder.endEncoding()
        }
        frame.pixels.withUnsafeBytes { raw in
            scanout.replace(region: MTLRegionMake2D(0,0,frame.width,frame.height), mipmapLevel: 0,
                            withBytes: raw.baseAddress!, bytesPerRow: frame.width*4)
        }
        // Diagonally interleaved positions in the rasterizer's actual 2x2 sample grid.
        let x = grid == 2 ? [0,1,1,0][phase] : 0
        let y = grid == 2 ? [0,1,0,1][phase] : 0
        var layout = SIMD4<UInt32>(UInt32(grid),UInt32(x),UInt32(y),0)
        guard let pass = command.makeComputeCommandEncoder() else { throw UpscaleError.unavailable }
        func dispatch(_ pipeline: MTLComputePipelineState, _ textures: [MTLTexture], _ w: Int, _ h: Int) {
            pass.setComputePipelineState(pipeline)
            for (i,t) in textures.enumerated() { pass.setTexture(t,index:i) }
            pass.dispatchThreads(MTLSize(width:w,height:h,depth:1), threadsPerThreadgroup:MTLSize(width:8,height:8,depth:1))
        }
        pass.setBytes(&layout,length:MemoryLayout.size(ofValue:layout),index:0)
        let now = luma[slot], prior = reset ? now : luma[1-slot]
        dispatch(prepare,[scanout,color,now],width,height)
        pass.memoryBarrier(scope:.textures)
        dispatch(match,[now,prior,tiles],tiles.width,tiles.height)
        pass.memoryBarrier(scope:.textures)
        dispatch(resolve,[now,prior,tiles,motion,reactive],width,height)
        pass.endEncoding()
        scaler.jitterOffsetX = grid == 2 ? (0.25 - 0.5 * Float(x)) : 0
        scaler.jitterOffsetY = grid == 2 ? (0.25 - 0.5 * Float(y)) : 0
        scaler.reset = reset
        scaler.encode(commandBuffer:command)
        slot = 1-slot; phase = (phase+1)%4
        previousSerial = frame.serial; previousTime = time; previousThumbnail = thumbnail
    }
}

// MetalFX Spatial: upscales one frame to the chosen output size. No history, so it is cheap.
final class SpatialUpscaler {
    static let supported = MTLCreateSystemDefaultDevice().map { MTLFXSpatialScalerDescriptor.supportsDevice($0) } ?? false
    let scaler: MTLFXSpatialScaler
    let output: MTLTexture
    private let input: MTLTexture
    private var previousSerial: UInt64?

    init(device: MTLDevice, frame: VideoFrame, width: Int, height: Int) throws {
        let d = MTLFXSpatialScalerDescriptor()
        d.inputWidth = frame.width; d.inputHeight = frame.height
        d.outputWidth = width; d.outputHeight = height
        d.colorTextureFormat = .bgra8Unorm
        d.outputTextureFormat = .bgra8Unorm
        d.colorProcessingMode = .perceptual
        guard let scaler = d.makeSpatialScaler(device: device) else { throw UpscaleError.unavailable }
        self.scaler = scaler
        let i = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: frame.width, height: frame.height, mipmapped: false)
        i.storageMode = .shared; i.usage = scaler.colorTextureUsage.union(.shaderRead)
        let o = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: width, height: height, mipmapped: false)
        o.storageMode = .private; o.usage = scaler.outputTextureUsage.union([.shaderRead, .pixelFormatView])
        guard let input = device.makeTexture(descriptor: i), let out = device.makeTexture(descriptor: o),
              let view = out.makeTextureView(pixelFormat: .bgra8Unorm_srgb) else { throw UpscaleError.unavailable }
        self.input = input; output = view
        scaler.colorTexture = input; scaler.outputTexture = out
        scaler.inputContentWidth = frame.width; scaler.inputContentHeight = frame.height
    }

    func fits(_ frame: VideoFrame, width: Int, height: Int) -> Bool {
        frame.width == input.width && frame.height == input.height && width == output.width && height == output.height
    }

    // Call only while previous GPU work has completed.
    func encode(_ frame: VideoFrame, on command: MTLCommandBuffer) {
        guard frame.serial != previousSerial else { return }
        frame.pixels.withUnsafeBytes { raw in
            input.replace(region: MTLRegionMake2D(0,0,frame.width,frame.height), mipmapLevel: 0,
                          withBytes: raw.baseAddress!, bytesPerRow: frame.width*4)
        }
        scaler.encode(commandBuffer: command)
        previousSerial = frame.serial
    }
}

#else
enum TemporalUpscaler { static let supported = false }
enum SpatialUpscaler { static let supported = false }
#endif
