import Foundation

/// 停顿期间用临时转写提前判断，最终文字一致时直接采用结果。
@MainActor
public final class EarlyJudge {
    public typealias Decide = @Sendable (String) async throws -> Verdict

    private let wakeWord: String
    private let limit: Int
    private let decide: Decide
    private var candidate: String?
    private var paused = false
    private var current: (key: String, task: Task<Verdict, any Error>)?
    public private(set) var attempts = 0
    public private(set) var reused = false

    /// 我限制每句话的提前次数，断断续续的长句不会反复消耗 token。
    public init(wakeWord: String, limit: Int = 2, decide: @escaping Decide) {
        self.wakeWord = wakeWord
        self.limit = limit
        self.decide = decide
    }

    public convenience init(wakeWord: String, using material: KeyMaterial) {
        // 内置分类器几乎没有等待，提前判断没有收益。
        self.init(wakeWord: wakeWord, limit: material.profile.service.api == .classifier ? 0 : 2) {
            try await Judge.decide($0, using: material)
        }
    }

    public func update(_ partial: String) {
        candidate = Policy.candidate(partial, wakeWord: wakeWord)
        start()
    }

    public func setPaused(_ value: Bool) {
        paused = value
        start()
    }

    private func start() {
        guard paused, attempts < limit, let candidate else { return }
        let key = Self.key(candidate)
        guard !key.isEmpty, current?.key != key else { return }
        current?.task.cancel()
        attempts += 1
        let decide = decide
        current = (
            key,
            Task {
                try Task.checkCancellation()
                return try await decide(candidate)
            }
        )
    }

    public func verdict(for command: String) async throws -> Verdict {
        paused = false
        if let current, current.key == Self.key(command) {
            let result = await withTaskCancellationHandler {
                await current.task.result
            } onCancel: {
                current.task.cancel()
            }
            try Task.checkCancellation()
            if case .success(let verdict) = result {
                reused = true
                return verdict
            }
        } else {
            cancel()
        }
        return try await decide(command)
    }

    public func cancel() {
        paused = false
        current?.task.cancel()
        current = nil
    }

    // 最终转写常会补上句号，问号和感叹号可能改变语气，仍按不同文字处理。
    private static func key(_ text: String) -> String {
        var rest = text[...]
        while let last = rest.last, last.isWhitespace || "。.，,、；;".contains(last) { rest.removeLast() }
        return String(rest)
    }
}
