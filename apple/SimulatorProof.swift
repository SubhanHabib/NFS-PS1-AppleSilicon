import Foundation
import ImageIO
import CoreGraphics
import UniformTypeIdentifiers

// Verification output is opt-in, simulator-only and located in Caches.
final class SimulatorProof {
    let enabled:Bool, steering:Bool
    let batch:Int
    private let lastRetailCapture:Int
    private let route:[(Int,Int,UInt16)]
    let dir:URL
    let title:String
    private var manual:UInt16?
    private let fm=FileManager.default
    init(_ id:String) {
        let env=ProcessInfo.processInfo.environment
        ps_test_reset()
        title=id
        enabled=env["PS1_EVIDENCE"]=="1"; steering=id=="high-stakes" && env["PS1_TEST_DRIVE"]=="1"
        // Bench runs drive the race too, but write no evidence.
        batch=enabled ? min(12,max(1,Int(env["PS1_TEST_BATCH"] ?? "") ?? 1)) : 1
        dir=FileManager.default.urls(for:.cachesDirectory,in:.userDomainMask)[0].appendingPathComponent("PS1-Proof/"+id)
        route=(env["PS1_TEST_PAD"] ?? "").split(separator:",").compactMap { token in
            let p=token.split(separator:":")
            guard p.count==3,let a=Int(p[0]),let b=Int(p[1]),b>=a,let m=UInt16(p[2],radix:16) else {return nil}
            return (a,b,m)
        }
        lastRetailCapture = max(67500, (route.map { $0.1 }.max() ?? 0) + 2000)
        if enabled {try? fm.createDirectory(at:dir,withIntermediateDirectories:true)}
    }
    func buttons(_ index:Int)->UInt16 {
        #if targetEnvironment(simulator)
        if enabled && title=="high-stakes" && (index==2000 || index==9200) {
            ps_test_audio(dir.appendingPathComponent(index==2000 ? "menu.pcm" : "race.pcm").path)
        }
        #endif
        if enabled && index%15==0 {
            let url=dir.appendingPathComponent("test-pad")
            manual=(try? String(contentsOf:url,encoding:.utf8)).flatMap { UInt16($0.trimmingCharacters(in:.whitespacesAndNewlines),radix:16) }
        }
        if let manual {return manual}
        if steering && index>=8050 && ps_test_finished()==0 {return ps_test_steer(UInt32(index))}
        return route.reduce(0){($1.0...$1.1).contains(index) ? $0 | $1.2 : $0}
    }
    func capture(_ image:CGImage,frame:Int) {
        guard enabled else {return}
        if frame%120<batch {
            try? String(frame).write(to:dir.appendingPathComponent("frame"),atomically:true,encoding:.utf8)
        }
        let interval=title=="high-stakes" ? (frame<9000 || frame>59500 ? 300 : 1800) : 60
        guard (title=="high-stakes" ? frame<=lastRetailCapture : frame<=1800),frame%interval<batch else {return}
        let url=dir.appendingPathComponent(String(format:"frame-%06d.png",frame))
        guard let dest=CGImageDestinationCreateWithURL(url as CFURL,UTType.png.identifier as CFString,1,nil) else {return}
        CGImageDestinationAddImage(dest,image,nil);CGImageDestinationFinalize(dest)
    }
}
