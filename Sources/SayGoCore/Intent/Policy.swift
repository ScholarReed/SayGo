import CryptoKit
import Foundation

public struct Policy: Sendable {
    private var recent = [SHA256.Digest: Date]()
    public init() {}

    public static func candidate(_ raw: String, wakeWord: String) -> String? {
        let phrase = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let word = wakeWord.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !phrase.isEmpty, phrase.count <= 2000 else { return nil }
        if word.isEmpty { return phrase }
        guard let prefix = phrase.range(of: word, options: [.anchored, .caseInsensitive, .widthInsensitive]) else {
            return nil
        }
        var rest = phrase[prefix.upperBound...]
        while let first = rest.first, first.isWhitespace || "，。,:：！!?？、".contains(first) { rest.removeFirst() }
        return rest.isEmpty ? nil : String(rest)
    }

    private func key(_ command: String) -> SHA256.Digest? {
        let name = command.lowercased().filter { !$0.isPunctuation && !$0.isWhitespace }
        return name.isEmpty ? nil : SHA256.hash(data: Data(name.utf8))
    }

    public mutating func reserve(_ command: String, now: Date = Date()) -> Bool {
        recent = recent.filter { abs(now.timeIntervalSince($0.value)) < 12 }
        guard let key = key(command), recent[key] == nil else { return false }
        recent[key] = now
        return true
    }

    public mutating func release(_ command: String) {
        if let key = key(command) { recent.removeValue(forKey: key) }
    }
}
