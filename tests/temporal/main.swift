// Run on a MetalFX-capable Mac. Pass the built app's default.metallib as argv[1].
import Foundation
import Metal
import MetalFX

let device = MTLCreateSystemDefaultDevice()!
let shaders = try device.makeLibrary(URL: URL(fileURLWithPath: CommandLine.arguments[1]))
let queue = device.makeCommandQueue()!
let w = 320, h = 240
func frame(_ serial: UInt64, shift: Int = 0, solid: Bool = false, grid: Int = 2) -> VideoFrame {
    var bytes = Data(count: w * h * grid * grid * 4)
    bytes.withUnsafeMutableBytes { (raw: UnsafeMutableRawBufferPointer) in
        let p = raw.bindMemory(to: UInt8.self)
        for y in 0..<(h*grid) { for x in 0..<(w*grid) {
            let index = (y*w*grid+x)*4
            let X = (x / grid - shift + w) % w, Y = y / grid
            let pattern = UInt8(30 + (X*X*17 + Y*Y*23 + X*Y*13) % 200)
            p[index] = solid ? 0 : pattern
            p[index+1] = solid ? 0 : pattern
            p[index+2] = solid ? 255 : pattern
        }}
    }
    return VideoFrame(pixels: bytes, width: w*grid, height: h*grid, grid: grid, serial: serial)
}
let first = frame(1)
let fx = try TemporalUpscaler(device: device, library: shaders, frame: first)
func run(_ frame: VideoFrame, time: Double) throws {
    let command = queue.makeCommandBuffer()!
    try fx.encode(frame,on:command,time:time)
    command.commit(); command.waitUntilCompleted()
    precondition(command.status == .completed, command.error.debugDescription)
}
func readPair(_ texture: MTLTexture, x: Int, y: Int) -> (Float,Float) {
    let buffer = device.makeBuffer(length:256,options:.storageModeShared)!
    let command = queue.makeCommandBuffer()!, blit = command.makeBlitCommandEncoder()!
    blit.copy(from:texture,sourceSlice:0,sourceLevel:0,sourceOrigin:MTLOrigin(x:x,y:y,z:0),
              sourceSize:MTLSize(width:1,height:1,depth:1),to:buffer,destinationOffset:0,
              destinationBytesPerRow:256,destinationBytesPerImage:256)
    blit.endEncoding(); command.commit(); command.waitUntilCompleted()
    precondition(command.status == .completed)
    let p = buffer.contents().assumingMemoryBound(to:Float16.self)
    return (Float(p[0]),Float(p[1]))
}
try run(first,time:0)
precondition(fx.output.width == 640 && fx.output.height == 480)
precondition(fx.scaler.jitterOffsetX == 0.25)
try run(frame(2, shift:8),time:0.03)
precondition(fx.scaler.jitterOffsetX == -0.25)
// Pattern translated eight pixels to the right. MetalFX needs velocity back to its old position.
let (mx,my) = readPair(fx.scaler.motionTexture!,x:102,y:98)
precondition(mx == -8 && my == 0, "Unexpected reprojection: \(mx), \(my)")
try run(frame(3,solid:true),time:0.06)
precondition(fx.scaler.jitterOffsetX == 0.25)
let (red,green) = readPair(fx.output,x:300,y:100)
precondition(red > 0.9 && green < 0.03, "The previous scene survived the cut")
try run(frame(4,solid:true),time:1.0)
precondition(fx.scaler.jitterOffsetX == 0.25 && fx.scaler.jitterOffsetY == 0.25)
precondition(!fx.fits(frame(5,grid:1)))
let single = frame(1,grid:1)
let plain = try TemporalUpscaler(device:device,library:shaders,frame:single)
let command = queue.makeCommandBuffer()!
try plain.encode(single,on:command,time:0)
command.commit(); command.waitUntilCompleted()
precondition(command.status == .completed && plain.scaler.jitterOffsetX == 0 && plain.scaler.jitterOffsetY == 0)
print("MetalFX passed on \(device.name)")
