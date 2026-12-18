import Darwin
import Foundation

public enum LinkError: String, Error, Sendable {
    case offline, alreadyRunning, invalidDirectory, invalidAddress, denied, timeout, malformed, tooLarge, io
}

private enum Unix {
    static let headerLimit = 4096
    static let maxResponse = 2_097_152

    static func address<T>(_ pathname: String, _ call: (UnsafePointer<sockaddr>, socklen_t) -> T) throws -> T {
        var address = sockaddr_un()
        let bytes = pathname.utf8CString
        guard !pathname.utf8.contains(0), bytes.count <= MemoryLayout.size(ofValue: address.sun_path) else {
            throw LinkError.invalidAddress
        }
        address.sun_family = sa_family_t(AF_UNIX)
        let length = socklen_t(MemoryLayout<sockaddr_un>.size)
        address.sun_len = UInt8(length)
        withUnsafeMutableBytes(of: &address.sun_path) { dst in
            bytes.withUnsafeBytes { src in dst.copyBytes(from: src) }
        }
        return withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { call($0, length) }
        }
    }

    static func socket() throws -> Int32 {
        let fd = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { throw LinkError.io }
        guard fcntl(fd, F_SETFD, FD_CLOEXEC) != -1 else {
            close(fd)
            throw LinkError.io
        }
        return fd
    }

    static func protect(_ fd: Int32, receive: Int) throws {
        var uid = uid_t.max
        var gid = gid_t.max
        var one: Int32 = 1
        var timeout = timeval(tv_sec: receive, tv_usec: 0)
        var writeTimeout = timeval(tv_sec: 2, tv_usec: 0)
        let length = socklen_t(MemoryLayout<timeval>.size)
        guard getpeereid(fd, &uid, &gid) == 0, uid == geteuid(),
            fcntl(fd, F_SETFD, FD_CLOEXEC) != -1,
            setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &one, 4) == 0,
            setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, length) == 0,
            setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &writeTimeout, length) == 0
        else {
            throw LinkError.denied
        }
    }

    static func send(_ fd: Int32, head: String, body: Data) throws {
        let message =
            head + "\r\nContent-Type: application/json\r\nContent-Length: \(body.count)\r\nConnection: close\r\n\r\n"
        try (Data(message.utf8) + body).withUnsafeBytes { raw in
            guard let base = raw.baseAddress else { throw LinkError.io }
            var sent = 0
            while sent < raw.count {
                let count = Darwin.write(fd, base.advanced(by: sent), raw.count - sent)
                if count == -1 && errno == EINTR { continue }
                guard count > 0 else { throw LinkError.io }
                sent += count
            }
        }
    }

    static func read(_ fd: Int32, request: Bool) throws -> (String, Data) {
        let deadline = ContinuousClock.now + .seconds(request ? 3 : 25)
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: request ? 4096 : 65536)
        let delimiter = Data("\r\n\r\n".utf8)
        var client = "local"
        var bodyStart: Int?
        var size = 0
        while ContinuousClock.now < deadline {
            let count = Darwin.read(fd, &buffer, buffer.count)
            if count == -1 && errno == EINTR { continue }
            guard count > 0 else { throw LinkError.io }
            data.append(contentsOf: buffer.prefix(count))
            if bodyStart == nil {
                guard let range = data.range(of: delimiter) else {
                    if data.count > headerLimit { throw LinkError.tooLarge }
                    continue
                }
                guard range.lowerBound <= headerLimit,
                    let head = String(data: data[..<range.lowerBound], encoding: .ascii)
                else { throw LinkError.malformed }
                let lines = head.components(separatedBy: "\r\n")
                guard
                    request
                        ? lines.first == "POST /mcp HTTP/1.1"
                        : (lines.first == "HTTP/1.1 200 OK" || lines.first == "HTTP/1.1 202 Accepted")
                else {
                    throw LinkError.malformed
                }
                var headers = [String: String]()
                for line in lines.dropFirst() {
                    guard let colon = line.firstIndex(of: ":") else { throw LinkError.malformed }
                    let key = line[..<colon].lowercased()
                    guard !key.isEmpty, headers[key] == nil else { throw LinkError.malformed }
                    headers[key] = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
                }
                guard headers["transfer-encoding"] == nil, headers["origin"] == nil,
                    !request || headers["host"] == "localhost",
                    headers["content-type"]?.lowercased().split(separator: ";").first == "application/json",
                    let length = headers["content-length"], !length.isEmpty,
                    length.utf8.allSatisfy({ (48...57).contains($0) }),
                    let n = Int(length), n <= (request ? MCP.limit : maxResponse)
                else { throw LinkError.malformed }
                client = headers["x-saygo-client"] ?? "local"
                bodyStart = range.upperBound
                size = n
            }
            if let offset = bodyStart, data.count >= offset + size {
                guard data.count == offset + size else { throw LinkError.malformed }
                return (client, Data(data.dropFirst(offset)))
            }
        }
        throw LinkError.timeout
    }
}

public struct LocalEndpoint: Sendable {
    public let folder: String
    public init(folder: String = FileManager.default.homeDirectoryForCurrentUser.appending(path: ".saygo").path) {
        self.folder = folder
    }
    public var path: String { folder + "/control.sock" }

    fileprivate func validate(create: Bool) throws {
        if create && mkdir(folder, 0o700) != 0 && errno != EEXIST { throw LinkError.invalidDirectory }
        var info = stat()
        guard lstat(folder, &info) == 0, info.st_mode & S_IFMT == S_IFDIR, info.st_uid == geteuid(),
            info.st_mode & 0o077 == 0
        else { throw create ? LinkError.invalidDirectory : LinkError.offline }
    }

    public func call(_ data: Data, client: String) throws -> Data? {
        guard data.count <= MCP.limit, MCP.clients.contains(client) else { throw LinkError.malformed }
        try validate(create: false)
        let fd = try Unix.socket()
        defer { close(fd) }
        guard try Unix.address(path, { Darwin.connect(fd, $0, $1) }) == 0 else { throw LinkError.offline }
        try Unix.protect(fd, receive: 24)
        try Unix.send(fd, head: "POST /mcp HTTP/1.1\r\nHost: localhost\r\nX-SayGo-Client: \(client)", body: data)
        let result = try Unix.read(fd, request: false).1
        return result.isEmpty ? nil : result
    }
}

// 我让监听器只负责接收连接。读写与长等待都有上限，避免单个慢客户端拖住其他任务。
public final class ControlSocket: Sendable {
    private let source: any DispatchSourceRead
    public typealias Handler = @Sendable (ToolRequest) async -> JSON

    public init(at endpoint: LocalEndpoint = LocalEndpoint(), handler: @escaping Handler) throws {
        try endpoint.validate(create: true)
        let lock = open(endpoint.folder + "/service.lock", O_RDWR | O_CREAT | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard lock >= 0 else { throw LinkError.invalidDirectory }
        var started = false
        defer { if !started { close(lock) } }
        guard flock(lock, LOCK_EX | LOCK_NB) == 0 else { throw LinkError.alreadyRunning }
        let fd = try Unix.socket()
        defer { if !started { close(fd) } }
        let path = endpoint.path
        var info = stat()
        if lstat(path, &info) == 0 {
            guard info.st_mode & S_IFMT == S_IFSOCK, info.st_uid == geteuid(), unlink(path) == 0 else {
                throw LinkError.invalidAddress
            }
        }
        guard try Unix.address(path, { Darwin.bind(fd, $0, $1) }) == 0 else { throw LinkError.invalidAddress }
        guard chmod(path, 0o600) == 0, fcntl(fd, F_SETFL, O_NONBLOCK) != -1, listen(fd, 16) == 0 else {
            unlink(path)
            throw LinkError.io
        }
        let queue = DispatchQueue(label: "SayGo.accept", qos: .userInitiated)
        let pool = DispatchQueue(label: "SayGo.sockets", qos: .userInitiated, attributes: .concurrent)
        let limit = DispatchSemaphore(value: 16)
        source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: queue)
        source.setEventHandler {
            for _ in 0..<16 {
                let peer = accept(fd, nil, nil)
                if peer < 0 { break }
                guard limit.wait(timeout: .now()) == .success else {
                    close(peer)
                    continue
                }
                pool.async {
                    do {
                        guard fcntl(peer, F_SETFL, 0) == 0 else { throw LinkError.io }
                        try Unix.protect(peer, receive: 2)
                        let (client, bytes) = try Unix.read(peer, request: true)
                        Task {
                            let response = await MCP.process(bytes, client: client, run: handler)
                            pool.async {
                                defer {
                                    close(peer)
                                    limit.signal()
                                }
                                do {
                                    try Unix.send(
                                        peer, head: response == nil ? "HTTP/1.1 202 Accepted" : "HTTP/1.1 200 OK",
                                        body: response ?? Data())
                                } catch { return }
                            }
                        }
                    } catch {
                        defer {
                            close(peer)
                            limit.signal()
                        }
                        do { try Unix.send(peer, head: "HTTP/1.1 400 Bad Request", body: Data()) } catch { return }
                    }
                }
            }
        }
        source.setCancelHandler {
            close(fd)
            unlink(path)
            close(lock)
        }
        started = true
        source.resume()
    }

    deinit { source.cancel() }
}
