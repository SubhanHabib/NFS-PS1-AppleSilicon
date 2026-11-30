import CoreGraphics
import Foundation
import QuartzCore
import os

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

// Hand-off from the game thread to the display. The game thread puts each new frame;
// the display takes the newest on each screen refresh. It also records the refresh
// clock (for the game thread's phase lock) and counts what happened on screen.
final class FrameMailbox {
    static let shared = FrameMailbox()
    private var lock = os_unfair_lock()
    private var frame: VideoFrame?
    private var lastRefresh: CFTimeInterval = 0
    private var refreshInterval: CFTimeInterval = 0
    private var putCount: UInt64 = 0, putAtLastShow: UInt64 = 0
    struct Counts { var shown: UInt64 = 0, dropped: UInt64 = 0, repeats: UInt64 = 0, busy: UInt64 = 0 }
    private var counts = Counts()

    func reset() {
        os_unfair_lock_lock(&lock)
        frame = nil; putCount = 0; putAtLastShow = 0; counts = Counts()
        os_unfair_lock_unlock(&lock)
    }
    func put(_ f: VideoFrame) {
        os_unfair_lock_lock(&lock); frame = f; putCount += 1; os_unfair_lock_unlock(&lock)
    }
    func latest() -> VideoFrame? {
        os_unfair_lock_lock(&lock); defer { os_unfair_lock_unlock(&lock) }
        return frame
    }
    func noteRefresh(_ t: CFTimeInterval) {
        os_unfair_lock_lock(&lock)
        let dt = t - lastRefresh
        if dt > 0.004 && dt < 0.05 {
            refreshInterval = refreshInterval == 0 ? dt : refreshInterval + (dt - refreshInterval) * 0.05
        }
        lastRefresh = t
        os_unfair_lock_unlock(&lock)
    }
    // Screen refresh time and interval, once it is steady.
    func displayClock() -> (last: CFTimeInterval, interval: CFTimeInterval)? {
        os_unfair_lock_lock(&lock); defer { os_unfair_lock_unlock(&lock) }
        guard refreshInterval > 0, CACurrentMediaTime() - lastRefresh < 0.1 else { return nil }
        return (lastRefresh, refreshInterval)
    }
    func noteShown(_ serial: UInt64) {
        os_unfair_lock_lock(&lock)
        counts.shown += 1
        // More than one new frame since the last refresh: the extra ones never reached the screen.
        if putCount > putAtLastShow + 1 { counts.dropped += putCount - putAtLastShow - 1 }
        putAtLastShow = putCount
        os_unfair_lock_unlock(&lock)
    }
    func noteRepeat() { os_unfair_lock_lock(&lock); counts.repeats += 1; os_unfair_lock_unlock(&lock) }
    func noteBusy() { os_unfair_lock_lock(&lock); counts.busy += 1; os_unfair_lock_unlock(&lock) }
    func snapshot() -> Counts {
        os_unfair_lock_lock(&lock); defer { os_unfair_lock_unlock(&lock) }
        return counts
    }
}
