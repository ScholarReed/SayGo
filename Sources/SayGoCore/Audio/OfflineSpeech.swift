import CryptoKit
import Foundation
import whisper

public struct SpeechPack: Sendable, Hashable, Identifiable {
    public let id: String
    public let title: String
    public let size: Int
    let digest: String
    public static let bundled = SpeechPack(
        id: "base-q5_1", title: "Whisper Base", size: 59_707_625,
        digest: "422f1ae452ade6f30a004d7e5c6a43195e4433bc370bf23fac9cc591f01a8898")
    public static let catalog: [SpeechPack] = [
        .bundled,
        .init(
            id: "tiny-q5_1", title: "Whisper Tiny", size: 32_152_673,
            digest: "818710568da3ca15689e31a743197b520007872ff9576237bda97bd1b469c3d7"),
        .init(
            id: "small-q5_1", title: "Whisper Small", size: 190_085_487,
            digest: "ae85e4a935d7a567bd102fe55afc16bb595bdb618e11b2fc7591bc08120411bb"),
        .init(
            id: "medium-q5_0", title: "Whisper Medium", size: 539_212_467,
            digest: "19fea4b380c3a618ec4723c3eef2eb785ffba0d0538cf43f8f235e7b3b34220f"),
        .init(
            id: "large-v3-turbo-q5_0", title: "Whisper Turbo", size: 574_041_195,
            digest: "394221709cd5ad1f40c46e6031ca61bce88931e6e088c188294c6d5a55ffa7e2"),
    ]
    public var filename: String { "ggml-" + id + ".bin" }
    public var included: Bool { self == Self.bundled }
    private static let directory = URL.applicationSupportDirectory.appending(
        path: "SayGo/Models", directoryHint: .isDirectory)
    private var location: URL? {
        if included { return CoreBundle.resources.url(forResource: filename, withExtension: nil, subdirectory: "Models") }
        return Self.directory.appending(path: filename)
    }
    public var present: Bool {
        guard let location,
            let info = try? location.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey, .isSymbolicLinkKey])
        else { return false }
        return info.isRegularFile == true && info.isSymbolicLink != true && info.fileSize == size
    }

    func verify(_ url: URL) throws {
        let attrs = try url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey, .isSymbolicLinkKey])
        guard attrs.isRegularFile == true, attrs.isSymbolicLink != true, attrs.fileSize == size else {
            throw ConnectionError.pack
        }
        let source = try FileHandle(forReadingFrom: url)
        defer { source.closeFile() }
        var hash = SHA256()
        while let bytes = try source.read(upToCount: 1_048_576), !bytes.isEmpty {
            try Task.checkCancellation()
            hash.update(data: bytes)
        }
        guard hash.finalize().map({ String(format: "%02x", $0) }).joined() == digest else { throw ConnectionError.pack }
    }

    fileprivate func verifiedLocation() throws -> URL {
        guard let file = location, present else { throw ConnectionError.pack }
        try verify(file)
        return file
    }

    @concurrent public func install(source: URL? = nil) async throws {
        guard !included, let target = location else { throw ConnectionError.pack }
        let folder = Self.directory
        try FileManager.default.createDirectory(
            at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let temporary = folder.appending(path: UUID().uuidString)
        defer {
            if FileManager.default.fileExists(atPath: temporary.path) { try? FileManager.default.removeItem(at: temporary) }
        }
        if let source {
            let scoped = source.startAccessingSecurityScopedResource()
            defer { if scoped { source.stopAccessingSecurityScopedResource() } }
            guard (try source.resourceValues(forKeys: [.fileSizeKey])).fileSize == size else { throw ConnectionError.pack }
            try FileManager.default.copyItem(at: source, to: temporary)
        } else {
            let revision = "5359861c739e955e79d9a303bcbc70fb988958b1"
            guard let url = URL(string: "https://huggingface.co/ggerganov/whisper.cpp/resolve/\(revision)/\(filename)")
            else { throw ConnectionError.address }
            let config = URLSessionConfiguration.ephemeral
            config.timeoutIntervalForResource = 1200
            config.urlCredentialStorage = nil
            config.httpCookieStorage = nil
            let session = URLSession(configuration: config)
            defer { session.finishTasksAndInvalidate() }
            let (file, response) = try await session.download(from: url)
            guard response.url?.scheme == "https", let status = response as? HTTPURLResponse, status.statusCode == 200 else {
                throw ConnectionError.service
            }
            try FileManager.default.moveItem(at: file, to: temporary)
        }
        try verify(temporary)
        try Task.checkCancellation()
        if FileManager.default.fileExists(atPath: target.path) {
            _ = try FileManager.default.replaceItemAt(target, withItemAt: temporary)
        } else {
            try FileManager.default.moveItem(at: temporary, to: target)
        }
    }

    public func remove() throws {
        guard !included, let file = location else { throw ConnectionError.pack }
        try FileManager.default.removeItem(at: file)
    }
}

public actor OfflineSpeech {
    public static let shared = OfflineSpeech()
    public static let languages = (0...whisper_lang_max_id()).compactMap { id -> String? in
        guard let language = whisper_lang_str(id) else { return nil }
        return String(cString: language)
    }

    private final class Context {
        let handle: OpaquePointer
        let model: String
        init(_ pack: SpeechPack) throws {
            let url = try pack.verifiedLocation()
            var config = whisper_context_default_params()
            config.use_gpu = true
            config.flash_attn = true
            guard let loaded = whisper_init_from_file_with_params(url.path, config) else { throw ConnectionError.pack }
            handle = loaded
            model = pack.id
        }
        deinit { whisper_free(handle) }
    }

    private var current: Context?
    private var evict: Task<Void, Never>?
    private init() {}

    public func prepareRuntime() {
        // 我只预热设备与计算管线，等到真正听写时再把模型权重载入内存。
        if !Task.isCancelled && current == nil { _ = ggml_backend_dev_count() }
    }

    public func release() {
        evict?.cancel()
        evict = nil
        current = nil
    }

    public func load(_ model: String) throws {
        try Task.checkCancellation()
        guard let pack = SpeechPack.catalog.first(where: { $0.id == model }), pack.present else {
            throw ConnectionError.pack
        }
        if current?.model != model {
            release()
            current = try Context(pack)
        }
        evict?.cancel()
        evict = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(180)) } catch { return }
            await self?.release()
        }
    }

    public func recognize(_ pcm: Data, model: String, language: String?) throws -> String {
        guard pcm.count > 0, pcm.count <= 960000, pcm.count % 2 == 0 else { throw ConnectionError.audio }
        let locale = language ?? "auto"
        guard locale == "auto" || Self.languages.contains(locale) else { throw ConnectionError.model }
        var frames: [Float] = []
        frames.reserveCapacity(max(16_000, pcm.count / 2))
        pcm.withUnsafeBytes { raw in
            for offset in stride(from: 0, to: raw.count, by: 2) {
                frames.append(Float(Int16(littleEndian: raw.loadUnaligned(fromByteOffset: offset, as: Int16.self))) / 32768)
            }
        }
        if !frames.contains(where: { abs($0) > 0.004 }) { throw ConnectionError.noSpeech }
        if frames.count < 16_000 { frames += [Float](repeating: 0, count: 16000 - frames.count) }
        try load(model)
        guard let ctx = current?.handle else { throw ConnectionError.pack }
        var options = whisper_full_default_params(WHISPER_SAMPLING_GREEDY)
        options.print_progress = false
        options.print_realtime = false
        options.print_timestamps = false
        options.print_special = false
        options.no_context = true
        options.no_timestamps = true
        options.translate = false
        options.temperature_inc = 0
        options.greedy.best_of = 1
        options.suppress_nst = true
        options.n_threads = Int32(min(6, max(2, ProcessInfo.processInfo.activeProcessorCount - 2)))
        options.abort_callback = { _ in Task.isCancelled }
        let status = locale.withCString { code -> Int32 in
            options.language = code
            return frames.withUnsafeBufferPointer { ptr in whisper_full(ctx, options, ptr.baseAddress, Int32(ptr.count)) }
        }
        try Task.checkCancellation()
        guard status == 0 else { throw ConnectionError.audio }
        let raw = (0..<whisper_full_n_segments(ctx)).compactMap { index -> String? in
            guard let text = whisper_full_get_segment_text(ctx, index) else { return nil }
            return String(cString: text)
        }.joined().trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty, raw.count <= 2000 else { throw ConnectionError.noSpeech }
        if locale == "zh" || (locale == "auto" && whisper_full_lang_id(ctx) == whisper_lang_id("zh")) {
            return raw.applyingTransform(.init("Traditional-Simplified"), reverse: false) ?? raw
        }
        return raw
    }
}
