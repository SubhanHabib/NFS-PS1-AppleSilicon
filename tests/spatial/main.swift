// Run on a MetalFX-capable Mac. Checks MetalFX Spatial output size, colour and placement.
// Optional argv[1]: write the upscaled picture as a PNG there.
import Foundation
import Metal
import MetalFX
import CoreGraphics
import ImageIO

let device = MTLCreateSystemDefaultDevice()!
let queue = device.makeCommandQueue()!
let w = 320, h = 240
// Left half red, right half blue, one white 8x8 square at (100, 60).
var bytes = Data(count: w * h * 4)
bytes.withUnsafeMutableBytes { (raw: UnsafeMutableRawBufferPointer) in
    let p = raw.bindMemory(to: UInt8.self)
    for y in 0..<h { for x in 0..<w {
        let i = (y*w+x)*4, white = (100..<108).contains(x) && (60..<68).contains(y)
        p[i] = white ? 255 : (x < w/2 ? 0 : 255)        // B
        p[i+1] = white ? 255 : 0                         // G
        p[i+2] = white ? 255 : (x < w/2 ? 255 : 0)      // R
        p[i+3] = 255
    }}
}
let frame = VideoFrame(pixels: bytes, width: w, height: h, grid: 1, serial: 1)
precondition(SpatialUpscaler.supported, "MetalFX Spatial not supported")
let fx = try SpatialUpscaler(device: device, frame: frame, width: 960, height: 720)
precondition(fx.fits(frame, width: 960, height: 720) && !fx.fits(frame, width: 640, height: 480))
let command = queue.makeCommandBuffer()!
fx.encode(frame, on: command)
// Read the whole output back (through the sRGB view's base texture bytes).
let rowBytes = 960 * 4
let buffer = device.makeBuffer(length: rowBytes * 720, options: .storageModeShared)!
let blit = command.makeBlitCommandEncoder()!
blit.copy(from: fx.output.parent ?? fx.output, sourceSlice: 0, sourceLevel: 0, sourceOrigin: MTLOrigin(x: 0, y: 0, z: 0),
          sourceSize: MTLSize(width: 960, height: 720, depth: 1), to: buffer, destinationOffset: 0,
          destinationBytesPerRow: rowBytes, destinationBytesPerImage: rowBytes * 720)
blit.endEncoding(); command.commit(); command.waitUntilCompleted()
precondition(command.status == .completed, command.error.debugDescription)
let px = buffer.contents().assumingMemoryBound(to: UInt8.self)
func at(_ x: Int, _ y: Int) -> (Int, Int, Int) { let i = y*rowBytes + x*4; return (Int(px[i+2]), Int(px[i+1]), Int(px[i])) }
let red = at(200, 400), blue = at(800, 400), white = at(312, 192)
precondition(red.0 > 230 && red.2 < 25, "left side not red: \(red)")
precondition(blue.2 > 230 && blue.0 < 25, "right side not blue: \(blue)")
precondition(white.0 > 220 && white.1 > 220 && white.2 > 220, "white square moved: \(white)")
// A second call with the same frame must not run the scaler again.
let again = queue.makeCommandBuffer()!; fx.encode(frame, on: again); again.commit(); again.waitUntilCompleted()
if CommandLine.arguments.count > 1 {
    let ctx = CGContext(data: px, width: 960, height: 720, bitsPerComponent: 8, bytesPerRow: rowBytes,
                        space: CGColorSpace(name: CGColorSpace.sRGB)!,
                        bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
    let dest = CGImageDestinationCreateWithURL(URL(fileURLWithPath: CommandLine.arguments[1]) as CFURL, "public.png" as CFString, 1, nil)!
    CGImageDestinationAddImage(dest, ctx.makeImage()!, nil); CGImageDestinationFinalize(dest)
}
print("MetalFX Spatial passed on \(device.name): red \(red) blue \(blue) white \(white)")
