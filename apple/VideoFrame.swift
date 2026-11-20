import CoreGraphics
import Foundation

struct VideoFrame {
    let pixels: Data
    let width: Int
    let height: Int
    let grid: Int
    let serial: UInt64

    var image: CGImage? {
        let flags = CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipFirst.rawValue).union(.byteOrder32Little)
        guard let provider = CGDataProvider(data: pixels as CFData) else { return nil }
        return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32,
                       bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: flags,
                       provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
    }

    // A small color thumbnail detects cuts, including between scenes with similar average luminance.
    func thumbnail() -> [SIMD3<Float>] {
        pixels.withUnsafeBytes { raw in
            let p = raw.bindMemory(to: UInt8.self)
            return (0..<96).map { i in
                let x = ((i % 12) * 2 + 1) * width / 24
                let y = ((i / 12) * 2 + 1) * height / 16
                let k = (y * width + x) * 4
                return SIMD3(Float(p[k]), Float(p[k+1]), Float(p[k+2])) / 255
            }
        }
    }
}
