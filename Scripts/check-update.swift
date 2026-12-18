import CryptoKit
import Foundation

let fm = FileManager.default
let root = URL(fileURLWithPath: fm.currentDirectoryPath)
let output = root.appending(path: ".artifacts/update-test-\(UUID().uuidString)")
let identity = root.resolvingSymlinksInPath().lastPathComponent.lowercased()
let bin =
    ProcessInfo.processInfo.environment["SPARKLE_BIN"].map { URL(fileURLWithPath: $0) }
    ?? root.appending(path: ".build/artifacts/\(identity)/Sparkle/bin")
let key = Curve25519.Signing.PrivateKey()
let published = "https://localhost/prelaunch/"
let zip = output.appending(path: "SayGo.zip")
let feed = output.appending(path: "appcast.xml")
let app = output.appending(path: "SayGo.app")
let plist = app.appending(path: "Contents/Info.plist")

@discardableResult
func run(_ path: String, _ arguments: [String], sign: Bool = false, reject: Bool = false) throws -> Data {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: path)
    p.arguments = arguments
    let stdin = Pipe()
    let stdout = Pipe()
    p.standardOutput = stdout
    p.standardError = FileHandle.nullDevice
    p.standardInput = stdin
    try p.run()
    if sign { try stdin.fileHandleForWriting.write(contentsOf: key.rawRepresentation.base64EncodedData() + Data([10])) }
    try stdin.fileHandleForWriting.close()
    let data = try stdout.fileHandleForReading.readToEnd() ?? Data()
    p.waitUntilExit()
    guard p.terminationReason == .exit, (p.terminationStatus != 0) == reject else {
        let tool = URL(fileURLWithPath: path).lastPathComponent
        print("Unexpected \(tool) result \(p.terminationStatus)")
        throw CocoaError(.fileReadCorruptFile)
    }
    return data
}

func verify(_ file: URL, signature: String? = nil, reject: Bool = false) throws {
    var args = ["--ed-key-file", "-", "--verify", file.path]
    if let signature { args.append(signature) }
    try run(bin.appending(path: "sign_update").path, args, sign: true, reject: reject)
}

func perform() throws {
    guard let original = CommandLine.arguments.dropFirst().first,
        original.hasSuffix(".app"), fm.fileExists(atPath: original)
    else { throw CocoaError(.fileNoSuchFile) }
    try fm.createDirectory(at: output, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: output) }
    // 我只改隔离副本，临时签名密钥留在进程和匿名管道里。
    try run("/usr/bin/ditto", [original, app.path])
    try run(
        "/usr/bin/plutil",
        ["-replace", "SUPublicEDKey", "-string", key.publicKey.rawRepresentation.base64EncodedString(), plist.path])
    try run("/usr/bin/codesign", ["--force", "--sign", "-", app.path])
    try run("/usr/bin/ditto", ["-c", "-k", "--keepParent", app.path, zip.path])
    try run(
        bin.appending(path: "generate_appcast").path,
        [
            "--ed-key-file", "-", "--maximum-deltas", "0",
            "--download-url-prefix", published, "-o", feed.path, output.path,
        ], sign: true)
    try verify(feed)
    let raw = try run(
        "/usr/bin/env", ["python3", "Scripts/validate_feed.py", feed.path, plist.path, published + "SayGo.zip"])
    let signature = String(decoding: raw, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    try verify(zip, signature: signature)
    guard let bytes = Data(base64Encoded: signature),
        key.publicKey.isValidSignature(bytes, for: try Data(contentsOf: zip, options: .mappedIfSafe))
    else {
        throw CocoaError(.fileReadCorruptFile)
    }
    let modified = try String(contentsOf: feed, encoding: .utf8).replacingOccurrences(of: "prelaunch/", with: "prelAunch/")
    try modified.write(to: feed, atomically: true, encoding: .utf8)
    try verify(feed, reject: true)
    let handle = try FileHandle(forUpdating: zip)
    try handle.seek(toOffset: 200)
    let byte = try handle.read(upToCount: 1)
    try handle.seek(toOffset: 200)
    try handle.write(contentsOf: Data([(byte?.first ?? 1) ^ 0x01]))
    try handle.close()
    try verify(zip, signature: signature, reject: true)
    print(
        "Passed: real Sparkle feed signing, version and bundle checks, Ed25519 archive verification, tampered XML and ZIP rejection."
    )
}

do { try perform() } catch {
    print("Isolated update check failed: \(error.localizedDescription)")
    exit(1)
}
