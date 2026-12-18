import CZlib
import Foundation

struct SpeechWire {
    let text: String
    let final: Bool
    static func request(_ bytes: Data, json: Bool = false, end: Bool = false) -> Data {
        let kind: UInt8 = json ? 0x10 : (end ? 0x22 : 0x20)
        var result = Data([0x11, kind, json ? 0x10 : 0, 0])
        withUnsafeBytes(of: UInt32(bytes.count).bigEndian) { result.append(contentsOf: $0) }
        result.append(bytes)
        return result
    }

    static func start() throws -> Data {
        let config: [String: Any] = [
            "user": ["uid": UUID().uuidString],
            "audio": ["format": "pcm", "codec": "raw", "rate": 16000, "bits": 16, "channel": 1],
            "request": ["model_name": "bigmodel", "enable_itn": true, "enable_punc": true, "show_utterances": true],
        ]
        return request(try JSONSerialization.data(withJSONObject: config), json: true)
    }

    init(_ message: Data) throws {
        let bytes = [UInt8](message)
        guard bytes.count >= 8, bytes[0] >> 4 == 1 else { throw ConnectionError.payload }
        let type = bytes[1] >> 4
        let flags = bytes[1] & 15
        var cursor = Int(bytes[0] & 15) * 4
        guard cursor >= 4, type == 9 || type == 15 else { throw ConnectionError.payload }
        func read() throws -> Int {
            guard cursor + 4 <= bytes.count else { throw ConnectionError.payload }
            defer { cursor += 4 }
            return bytes[cursor..<(cursor + 4)].reduce(0) { ($0 << 8) | Int($1) }
        }
        if type == 15 {
            switch try read() {
            case 45_000_081, 45_000_292: throw ConnectionError.limit
            case 45_000_002, 45_000_003: throw ConnectionError.noSpeech
            default: throw ConnectionError.speech
            }
        }
        let seq = flags & 1 == 1 ? try read() : 0
        if flags & 4 == 4 { _ = try read() }
        final = flags & 2 != 0 || seq >= 0x8000_0000
        let size = try read()
        guard size <= 1_048_576, cursor + size == bytes.count else { throw ConnectionError.payload }
        if size == 0 {
            text = ""
            return
        }
        var body = Data(bytes[cursor...])
        switch bytes[2] & 15 {
        case 0: break
        case 1: body = try Self.gunzip(body)
        default: throw ConnectionError.payload
        }
        guard let response = try JSONSerialization.jsonObject(with: body) as? [String: Any] else {
            throw ConnectionError.payload
        }
        if let code = response["code"] as? Int, code != 0 && code != 20_000_000 { throw ConnectionError.speech }
        let root = response["payload_msg"] as? [String: Any] ?? response
        if let part = root["result"] as? [String: Any] {
            text = part["text"] as? String ?? ""
        } else if let pieces = root["result"] as? [[String: Any]] {
            text = pieces.compactMap { $0["text"] as? String }.joined()
        } else if root["result"] == nil && !final {
            text = ""
        } else {
            throw ConnectionError.payload
        }
    }

    private static func gunzip(_ input: Data) throws -> Data {
        var z = z_stream()
        guard inflateInit2_(&z, 31, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size)) == Z_OK else {
            throw ConnectionError.payload
        }
        defer { inflateEnd(&z) }
        return try input.withUnsafeBytes { raw in
            z.next_in = UnsafeMutablePointer(mutating: raw.bindMemory(to: Bytef.self).baseAddress)
            z.avail_in = uInt(raw.count)
            var result = Data()
            var part = [UInt8](repeating: 0, count: 8192)
            repeat {
                let status = part.withUnsafeMutableBufferPointer { buffer in
                    z.next_out = buffer.baseAddress
                    z.avail_out = uInt(buffer.count)
                    return inflate(&z, Z_NO_FLUSH)
                }
                guard status == Z_OK || status == Z_STREAM_END else { throw ConnectionError.payload }
                result.append(contentsOf: part.prefix(part.count - Int(z.avail_out)))
                guard result.count <= 2_097_152 else { throw ConnectionError.payload }
                if status == Z_STREAM_END { return result }
            } while z.avail_in > 0 || z.avail_out == 0
            throw ConnectionError.payload
        }
    }
}
