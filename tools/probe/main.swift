import Foundation
do {
    let info = try Disc.inspect(URL(fileURLWithPath: CommandLine.arguments[1]))
    let encoder=JSONEncoder(); encoder.outputFormatting=[.prettyPrinted,.sortedKeys]
    print(String(decoding:try encoder.encode(info),as:UTF8.self))
} catch { FileHandle.standardError.write(Data((error.localizedDescription+"\n").utf8));exit(1) }
