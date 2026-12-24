import Foundation
import QuartzCore

// Opt-in timing record for test runs. Nothing happens unless PS1_BENCH is set.
//   PS1_BENCH=90           seconds to record after the fast-forward
//   PS1_BENCH_FAST=8000    frames to run unpaced first (menus), no record
//   PS1_BENCH_LABEL=name   file name under Caches/PS1-Bench
//   PS1_BENCH_FRESH=1      use an empty memory card in Caches
//   PS1_BENCH_MUTE=1       play at zero volume
// Writes one CSV row per second and a JSON summary, then quits the app.
final class Bench {
    static let shared: Bench? = {
        let env = ProcessInfo.processInfo.environment
        guard let s = env["PS1_BENCH"], let seconds = Double(s), seconds > 0 else { return nil }
        return Bench(seconds: seconds, env: env)
    }()

    let seconds: Double
    let fastForwardFrames: Int
    let freshCards: Bool
    let cards: URL
    private let dir: URL
    private let label: String
    private var started: CFTimeInterval = 0
    private var bucketStart: CFTimeInterval = 0
    private var rows = ["t,frames,skipped,shown,dropped,repeats,busy,work_p50_ms,work_max_ms,late_max_ms,audio_level,audio_ratio,underruns,gap_frames,fed,played,thermal"]
    private var bucketWork: [Double] = [], allWork: [Double] = [], allLate: [Double] = []
    private var bucketLate = 0.0, bucketFrames = 0, bucketSkipped = 0
    private var totalFrames = 0, totalSkipped = 0
    private var lastCounts = FrameMailbox.Counts()
    private var lastAudio = PSAudioStats()
    private var firstAudio = PSAudioStats()
    private var firstCounts = FrameMailbox.Counts()
    private(set) var finished = false
    private var pauseAt: [Double]

    private init(seconds: Double, env: [String: String]) {
        self.seconds = seconds
        fastForwardFrames = Int(env["PS1_BENCH_FAST"] ?? "") ?? 0
        freshCards = env["PS1_BENCH_FRESH"] == "1"
        // PS1_BENCH_PAUSE=10,20: leave the game for 3 s at these seconds.
        pauseAt = (env["PS1_BENCH_PAUSE"] ?? "").split(separator: ",").compactMap { Double($0) }.sorted()
        label = env["PS1_BENCH_LABEL"] ?? "bench"
        dir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("PS1-Bench")
        cards = dir.appendingPathComponent("Cards-" + label)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        if freshCards { try? FileManager.default.removeItem(at: cards) }
    }

    func begin(fps: Double) {}

    func takePause() -> Bool {
        guard started > 0, let first = pauseAt.first, CACurrentMediaTime() - started >= first else { return false }
        pauseAt.removeFirst()
        return true
    }

    func frame(index: Int, work: Double, late: Double, skipped: Bool) {
        let now = CACurrentMediaTime()
        if started == 0 {
            started = now; bucketStart = now
            ps_audio_stats(&firstAudio); lastAudio = firstAudio
            firstCounts = FrameMailbox.shared.snapshot(); lastCounts = firstCounts
            return
        }
        bucketFrames += 1; totalFrames += 1
        if skipped { bucketSkipped += 1; totalSkipped += 1 }
        bucketWork.append(work * 1000); allWork.append(work * 1000)
        bucketLate = max(bucketLate, late * 1000); allLate.append(late * 1000)
        if now - bucketStart >= 1 { flush(now) }
        if now - started >= seconds { finished = true }
    }

    private func flush(_ now: CFTimeInterval) {
        var audio = PSAudioStats(); ps_audio_stats(&audio)
        let counts = FrameMailbox.shared.snapshot()
        let sorted = bucketWork.sorted()
        let row: [String] = [
            String(format: "%.1f", now - started), "\(bucketFrames)", "\(bucketSkipped)",
            "\(counts.shown - lastCounts.shown)", "\(counts.dropped - lastCounts.dropped)",
            "\(counts.repeats - lastCounts.repeats)", "\(counts.busy - lastCounts.busy)",
            String(format: "%.2f", sorted.isEmpty ? 0 : sorted[sorted.count / 2]),
            String(format: "%.2f", sorted.last ?? 0), String(format: "%.2f", bucketLate),
            "\(audio.level)", String(format: "%.5f", audio.ratio),
            "\(audio.underruns - lastAudio.underruns)", "\(audio.gapFrames - lastAudio.gapFrames)",
            "\(audio.fed - lastAudio.fed)", "\(audio.played - lastAudio.played)",
            "\(ProcessInfo.processInfo.thermalState.rawValue)"]
        rows.append(row.joined(separator: ","))
        lastAudio = audio; lastCounts = counts
        bucketWork.removeAll(keepingCapacity: true); bucketLate = 0; bucketFrames = 0; bucketSkipped = 0
        bucketStart = now
    }

    private func percentile(_ values: [Double], _ p: Double) -> Double {
        guard !values.isEmpty else { return 0 }
        let s = values.sorted()
        return s[min(s.count - 1, Int(Double(s.count) * p))]
    }

    func finish() {
        let now = CACurrentMediaTime()
        flush(now)
        var audio = PSAudioStats(); ps_audio_stats(&audio)
        let counts = FrameMailbox.shared.snapshot()
        let elapsed = now - started
        let summary: [String: Any] = [
            "label": label, "seconds": elapsed,
            "frames_per_second": Double(totalFrames) / elapsed,
            "skipped_frames": totalSkipped,
            "shown_per_second": Double(counts.shown - firstCounts.shown) / elapsed,
            "dropped_frames": counts.dropped - firstCounts.dropped,
            "display_busy": counts.busy - firstCounts.busy,
            "work_ms_p50": percentile(allWork, 0.5), "work_ms_p95": percentile(allWork, 0.95),
            "work_ms_p99": percentile(allWork, 0.99), "work_ms_max": allWork.max() ?? 0,
            "late_ms_p95": percentile(allLate, 0.95), "late_ms_p99": percentile(allLate, 0.99),
            "late_ms_max": allLate.max() ?? 0,
            "late_over_2ms": allLate.filter { $0 > 2 }.count,
            "audio_underruns": audio.underruns - firstAudio.underruns,
            "audio_gap_ms": Double(audio.gapFrames - firstAudio.gapFrames) / 44.1,
            "audio_dropped_frames": audio.dropped - firstAudio.dropped,
            "audio_fed_per_second": Double(audio.fed - firstAudio.fed) / elapsed,
            "audio_played_per_second": Double(audio.played - firstAudio.played) / elapsed,
            "thermal_end": ProcessInfo.processInfo.thermalState.rawValue,
        ]
        try? rows.joined(separator: "\n").appending("\n").write(to: dir.appendingPathComponent(label + ".csv"), atomically: true, encoding: .utf8)
        if let data = try? JSONSerialization.data(withJSONObject: summary, options: [.prettyPrinted, .sortedKeys]) {
            try? data.write(to: dir.appendingPathComponent(label + ".json"))
        }
        FileHandle.standardError.write("PS1_BENCH wrote \(dir.path)/\(label).json\n".data(using: .utf8)!)
    }
}
