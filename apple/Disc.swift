import Foundation
import CryptoKit

struct DiscError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

struct Revision: Codable, Identifiable {
    let id: String
    let title: String
    let boot: String
    let executable: String
    let layout: String
}

struct DiscInfo: Codable {
    let cue: String
    let boot: String
    let executable: String
    let layout: String
    let entryPC: UInt32
    let loadAddress: UInt32
    let payloadBytes: UInt32
    let mediaBytes: Int
    func match(_ catalog: [Revision]) throws -> Revision {
        guard let match = catalog.first(where: {
            $0.boot == boot && $0.executable == executable && $0.layout == layout
        }) else { throw DiscError("This disc boots \(boot). Its executable and track layout have no matching native module in this build.") }
        return match
    }
}

private func digest(_ data: Data) -> String { SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined() }
private func readLE32(_ data: Data, _ offset: Int) -> UInt32 {
    data.withUnsafeBytes { UInt32(littleEndian: $0.loadUnaligned(fromByteOffset: offset, as: UInt32.self)) }
}

private struct DiscFile {
    let url: URL
    let size: Int
    var sectorSize: Int = 0
}
private struct Track {
    let file: Int
    let mode: String
    var indexes: [(Int, Int)] = []
}

// All supported modules consume the original CUE and complete binary tracks.
// Copy into an uncommitted directory and fingerprint the exact bytes copied.
enum Disc {
    private static let fm = FileManager.default
    private static func fields(_ text: String, _ expression: String) -> [String]? {
        guard let re = try? NSRegularExpression(pattern: expression, options: .caseInsensitive),
              let m = re.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) else { return nil }
        return (1..<m.numberOfRanges).map { Range(m.range(at: $0), in: text).map { String(text[$0]) } ?? "" }
    }
    private static func msf(_ text: String) throws -> Int {
        let a = text.split(separator: ":").compactMap { Int($0) }
        guard a.count == 3, a[0] >= 0, a[0] <= 999, (0..<60).contains(a[1]), (0..<75).contains(a[2]) else { throw DiscError("Invalid CUE time \(text).") }
        return (a[0]*60+a[1])*75+a[2]
    }
    private static func fileSize(_ url: URL) throws -> Int {
        let values = try url.resourceValues(forKeys: [.isRegularFileKey,.isSymbolicLinkKey,.fileSizeKey])
        guard values.isRegularFile == true, values.isSymbolicLink != true, let n = values.fileSize else { throw DiscError("Expected a regular disc file at \(url.lastPathComponent).") }
        return n
    }
    static func inspect(_ folder: URL, copyTo destination: URL? = nil,
                        progress: (Double) -> Void = { _ in }) throws -> DiscInfo {
        let cues = try fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil, options: .skipsHiddenFiles).filter { $0.pathExtension.lowercased() == "cue" }
        guard cues.count == 1, let cue = cues.first else { throw DiscError("Choose one disc folder containing one CUE and every referenced BIN track.") }
        guard try fileSize(cue) < 256*1024 else { throw DiscError("CUE sheet is too large.") }
        let cueBytes = try Data(contentsOf: cue)
        guard let text = String(data: cueBytes, encoding: .utf8) ?? String(data: cueBytes, encoding: .isoLatin1) else { throw DiscError("Unreadable CUE sheet.") }
        var files: [DiscFile] = [], tracks: [Track] = [], layout: [String] = []
        for piece in text.components(separatedBy: .newlines) {
            let line = piece.trimmingCharacters(in: .whitespacesAndNewlines)
            if line.isEmpty { continue }
            let command = line.split(whereSeparator: { $0.isWhitespace }).first?.uppercased()
            if ["REM","TITLE","PERFORMER","SONGWRITER"].contains(command ?? "") { continue }
            if let f = fields(line, #"^FILE\s+(?:"([^"]+)"|([^"\s]+))\s+BINARY$"#) {
                let name = f[0].isEmpty ? f[1] : f[0]
                guard !name.isEmpty, name != ".", name != "..", !name.contains("/"), !name.contains("\\"), !name.contains(":"), !name.hasPrefix("."), name.lowercased() != cue.lastPathComponent.lowercased(), !files.contains(where: { $0.url.lastPathComponent.caseInsensitiveCompare(name) == .orderedSame }) else { throw DiscError("Unsupported or duplicate CUE track path.") }
                let url = folder.appendingPathComponent(name)
                guard let size = try? fileSize(url), size > 0 else { throw DiscError("Missing track \(name). Select the enclosing folder with the CUE and all BIN files.") }
                files.append(DiscFile(url: url, size: size)); layout.append("FILE \(files.count)")
            } else if let t = fields(line, #"^TRACK\s+(\d{1,2})\s+(AUDIO|MODE1/2048|MODE1/2352|MODE2/2352)$"#),
                      let n = Int(t[0]), n == tracks.count+1, !files.isEmpty {
                let mode = t[1].uppercased(), size = mode=="MODE1/2048" ? 2048 : 2352
                let i = files.count-1
                guard files[i].sectorSize == 0 || files[i].sectorSize == size else { throw DiscError("Mixed sector widths in one track file.") }
                files[i].sectorSize = size
                tracks.append(Track(file: i, mode: mode)); layout.append("TRACK \(n) \(mode)")
            } else if let index = fields(line, #"^INDEX\s+(\d{1,2})\s+(\d{1,3}:\d\d:\d\d)$"#), !tracks.isEmpty, let n = Int(index[0]) {
                let i=tracks.count-1, time=try msf(index[1]), file=files[tracks[i].file]
                guard tracks[i].file == files.count-1, time < file.size/file.sectorSize,
                      tracks[i].indexes.last.map({ n > $0.0 && time >= $0.1 }) ?? (n == 0 || n == 1) else { throw DiscError("Invalid track index order or position.") }
                tracks[i].indexes.append((n,time)); layout.append("INDEX \(n) \(time)")
            } else if let gap = fields(line, #"^(PREGAP|POSTGAP)\s+(\d{1,3}:\d\d:\d\d)$"#), !tracks.isEmpty {
                layout.append("\(gap[0].uppercased()) \(try msf(gap[1]))")
            } else if let flag = fields(line, #"^FLAGS\s+([A-Z0-9 ]+)$"#), !tracks.isEmpty {
                layout.append("FLAGS "+flag[0].uppercased())
            } else { throw DiscError("Unsupported CUE directive or track order: \(line)") }
        }
        guard let dataTrack = tracks.first, dataTrack.mode != "AUDIO", tracks.allSatisfy({ $0.indexes.contains(where: { $0.0==1 }) }),
              files.allSatisfy({ $0.sectorSize>0 && $0.size % $0.sectorSize == 0 }) else { throw DiscError("Disc requires a data track, full sectors, and INDEX 01 for every track.") }
        let total = files.reduce(0) { $0+$1.size }
        var copied = 0
        for file in files {
            let source = try FileHandle(forReadingFrom: file.url)
            defer { try? source.close() }
            var target: FileHandle?
            if let out = destination {
                let targetURL=out.appendingPathComponent(file.url.lastPathComponent)
                guard fm.createFile(atPath: targetURL.path, contents: nil) else { throw DiscError("Cannot create imported track.") }
                target=try FileHandle(forWritingTo: targetURL)
            }
            defer { try? target?.close() }
            var hash = SHA256(), count = 0
            // Each 1 MB read is autoreleased: drain it per chunk, or a full-disc check holds the whole disc in memory.
            while let bytes = try autoreleasepool(invoking: { try source.read(upToCount: 1<<20) }), !bytes.isEmpty {
                try target?.write(contentsOf: bytes)
                hash.update(data: bytes); copied += bytes.count; count += bytes.count
                progress(Double(copied)/Double(total))
            }
            guard count == file.size else { throw DiscError("Track changed during import.") }
            try target?.synchronize()
            layout.append("DATA \(count) "+hash.finalize().map { String(format: "%02x",$0) }.joined())
        }
        if let out = destination { try cueBytes.write(to: out.appendingPathComponent(cue.lastPathComponent), options: .atomic) }
        let file=files[dataTrack.file]
        let dataURL=(destination ?? folder).appendingPathComponent(file.url.lastPathComponent)
        let handle=try FileHandle(forReadingFrom: dataURL)
        defer { try? handle.close() }
        let first=dataTrack.indexes.first(where: { $0.0==1 })!.1
        func extent(_ sector: Int, _ count: Int) throws -> Data {
            let sectors=(count+2047)/2048
            guard (0...16*1024*1024).contains(count), first+sector+sectors<=file.size/file.sectorSize else { throw DiscError("ISO9660 extent is outside the data track.") }
            var result=Data()
            try handle.seek(toOffset: UInt64((first+sector)*file.sectorSize))
            for _ in 0..<sectors {
                guard let raw=try handle.read(upToCount: file.sectorSize),raw.count==file.sectorSize else { throw DiscError("Incomplete data sector.") }
                let offset=dataTrack.mode=="MODE2/2352" ? 24 : file.sectorSize==2352 ? 16 : 0
                if offset==24 && (raw[15] != 2 || raw[18]&32 != 0) { throw DiscError("Expected Mode 2 Form 1 filesystem sector.") }
                result.append(raw[offset..<offset+min(2048,count-result.count)])
            }
            return result
        }
        let pvd=try extent(16,2048)
        guard pvd[0]==1, String(decoding:pvd[1..<6],as:UTF8.self)=="CD001",pvd[128]==0,pvd[129]==8 else { throw DiscError("Missing PS1 ISO9660 volume descriptor.") }
        let root=(Int(readLE32(pvd,158)),Int(readLE32(pvd,166)))
        func lookup(_ path: String) throws -> Data {
            var e=root
            for part in path.replacingOccurrences(of:"\\",with:"/").split(separator:"/") {
                let directory=try extent(e.0,e.1)
                var offset=0, found=false
                while offset<directory.count {
                    let n=Int(directory[offset])
                    if n==0 {offset += 2048-offset%2048; continue}
                    guard n>=34,offset+n<=directory.count else {throw DiscError("Malformed ISO directory record.")}
                    let length=Int(directory[offset+32])
                    guard length<=n-33 else { throw DiscError("Invalid ISO filename length.") }
                    let name=String(decoding:directory[(offset+33)..<(offset+33+length)],as:UTF8.self)
                    if name.split(separator:";").first?.uppercased()==part.split(separator:";").first?.uppercased() {
                        e=(Int(readLE32(directory,offset+2)),Int(readLE32(directory,offset+10)));found=true;break
                    }
                    offset+=n
                }
                if !found {throw DiscError("Missing \(part) in the disc filesystem.")}
            }
            return try extent(e.0,e.1)
        }
        let cnf=String(decoding:try lookup("SYSTEM.CNF"),as:UTF8.self)
        guard let boot=cnf.components(separatedBy:.newlines).compactMap({ fields($0.trimmingCharacters(in:.whitespaces),#"^BOOT\s*=\s*cdrom:\s*[\\/]*([^;\s]+)(?:;\d+)?\s*$"#)?.first }).first else { throw DiscError("SYSTEM.CNF has no PS1 BOOT entry.") }
        let exe=try lookup(boot)
        guard exe.count>=2048,String(decoding:exe.prefix(8),as:UTF8.self)=="PS-X EXE" else {throw DiscError("Boot file has no PS-X EXE header.")}
        let entry=readLE32(exe,16), load=readLE32(exe,24),payload=readLE32(exe,28)
        guard payload>0,Int(payload)<=exe.count-2048,entry>=load,UInt64(entry)<UInt64(load)+UInt64(payload),entry%4==0 else {throw DiscError("Invalid PS-X EXE entry or segment length.")}
        return DiscInfo(cue:cue.lastPathComponent,boot:boot.uppercased(),executable:digest(exe),
                        layout:digest(Data(layout.joined(separator:"\n").utf8)), entryPC:entry,loadAddress:load,payloadBytes:payload,mediaBytes:total+cueBytes.count)
    }
}
