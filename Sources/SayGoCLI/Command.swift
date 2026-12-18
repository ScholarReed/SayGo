import Darwin
import Foundation
import SayGoLink

@main
enum SayGoCommand {
    static var endpoint: LocalEndpoint {
        if let path = ProcessInfo.processInfo.environment["SAYGO_SOCKET_DIR"], path.hasPrefix("/") {
            return LocalEndpoint(folder: path)
        }
        return LocalEndpoint()
    }

    static let usage = """
        saygoctl mcp [--client claude-code|codex|workbench|local]
        saygoctl health [--inspect-handoff]
        saygoctl submit [--mode preview|draft|send] [--request-key KEY] [--expect-app BUNDLE_ID] [--timeout SECONDS] [--wait-ms MS] --stdin
        saygoctl watch TASK_ID [--screen FILE.jpg]
        saygoctl status|wait|result|cancel TASK_ID [--wait-ms MS]
        Use --stdin to keep instructions out of process listings and shell history.
        """

    static func main() {
        let args = Array(CommandLine.arguments.dropFirst())
        if args.isEmpty || args == ["--help"] {
            print(usage)
            return
        }
        if args == ["--version"] {
            print(MCP.version)
            return
        }
        if args.first == "mcp" {
            let client = args.count == 3 && args[1] == "--client" ? args[2] : "local"
            guard args.count == 1 || (args.count == 3 && args[1] == "--client"), MCP.clients.contains(client) else {
                exit(64)
            }
            serve(client: client)
            return
        }
        if args.first == "watch" {
            watch(Array(args.dropFirst()))
            return
        }
        do {
            let op = try parse(args)
            let data = try endpoint.call(MCP.request(op).bytes, client: "cli")
            guard let data, let message = try? JSONDecoder().decode(JSON.self, from: data),
                let value = message["result"]?["structuredContent"]
            else { throw LinkError.malformed }
            emit(value.bytes)
            if value["error"] != nil || value["status"] == "failed" { exit(1) }
        } catch LinkError.offline {
            emit(JSON.object(["error": "offline", "detail": "Open SayGo and enable the local service."]).bytes)
            exit(69)
        } catch LinkError.invalidAddress {
            FileHandle.standardError.write(Data((usage + "\n").utf8))
            exit(64)
        } catch {
            emit(JSON.object(["error": "connection_lost", "detail": "Check task history before retrying."]).bytes)
            exit(74)
        }
    }

    static func parse(_ input: [String]) throws -> ToolRequest {
        var args = input[...]
        guard let verb = args.popFirst(), ["health", "submit", "status", "result", "cancel", "wait"].contains(verb) else {
            throw LinkError.invalidAddress
        }
        var fields = [String: JSON]()
        if verb != "submit" && verb != "health" {
            guard let id = args.popFirst() else { throw LinkError.invalidAddress }
            fields["taskId"] = .string(id)
        }
        while let flag = args.popFirst() {
            if flag == "--inspect-handoff" {
                guard verb == "health" else { throw LinkError.invalidAddress }
                fields["inspectHandoff"] = true
                continue
            }
            if flag == "--stdin" {
                guard verb == "submit", fields["instruction"] == nil else { throw LinkError.invalidAddress }
                var input = Data()
                while let chunk = try FileHandle.standardInput.read(upToCount: 8192), !chunk.isEmpty {
                    guard input.count + chunk.count <= MCP.limit else { throw LinkError.tooLarge }
                    input.append(chunk)
                }
                guard let instruction = String(data: input, encoding: .utf8) else { throw LinkError.invalidAddress }
                fields["instruction"] = .string(instruction)
                continue
            }
            if !flag.hasPrefix("--"), verb == "submit", fields["instruction"] == nil {
                fields["instruction"] = .string(flag)
                continue
            }
            guard let value = args.popFirst() else { throw LinkError.invalidAddress }
            switch flag {
            case "--mode": fields["mode"] = .string(value)
            case "--request-key": fields["requestKey"] = .string(value)
            case "--expect-app": fields["expectedApp"] = .string(value)
            case "--wait-ms", "--timeout":
                guard let n = Int64(value) else { throw LinkError.invalidAddress }
                fields[flag == "--timeout" ? "timeoutSeconds" : "waitMs"] = .number(n)
            default: throw LinkError.invalidAddress
            }
        }
        return ToolRequest(name: verb == "health" ? "saygo_health" : "skydive_" + verb, arguments: fields, client: "cli")
    }

    /// 持续输出新步骤，每行一个 JSON。指定文件时，最新画面会覆盖写入该文件。
    private static func watch(_ args: [String]) {
        guard let id = args.first, args.count == 1 || (args.count == 3 && args[1] == "--screen") else {
            FileHandle.standardError.write(Data((usage + "\n").utf8))
            exit(64)
        }
        let screen = args.count == 3 ? URL(fileURLWithPath: args[2]) : nil
        var cursor: Int64 = 0
        while true {
            let fields: [String: JSON] = [
                "taskId": .string(id), "after": .number(cursor), "waitMs": 15000, "includeScreen": .bool(screen != nil),
            ]
            let request = MCP.request(ToolRequest(name: "skydive_watch", arguments: fields, client: "cli"))
            guard let data = try? endpoint.call(request.bytes, client: "cli"),
                let result = (try? JSONDecoder().decode(JSON.self, from: data))?["result"],
                let value = result["structuredContent"]
            else {
                emit(JSON.object(["error": "connection_lost", "detail": "Check task history before retrying."]).bytes)
                exit(74)
            }
            if let screen, case .list(let parts) = result["content"],
                let image = parts.first(where: { $0["type"] == "image" })?["data"]?.string.flatMap({
                    Data(base64Encoded: $0)
                })
            {
                do { try image.write(to: screen, options: .atomic) } catch {
                    FileHandle.standardError.write(Data("Cannot write the screenshot.\n".utf8))
                    exit(73)
                }
            }
            emit(value.bytes)
            if value["error"] != nil { exit(1) }
            if value["terminal"] == true { return }
            if let next = value["cursor"]?.integer { cursor = Int64(next) }
        }
    }

    private static func emit(_ data: Data) {
        FileHandle.standardOutput.write(data + Data([10]))
    }

    static func serve(client: String) {
        let workers = DispatchQueue(label: "SayGo.stdio", attributes: .concurrent)
        let output = DispatchQueue(label: "SayGo.stdout")
        let active = DispatchGroup()
        let gate = DispatchSemaphore(value: 8)
        let endpoint = Self.endpoint
        func respond(_ line: Data) {
            gate.wait()
            workers.async(group: active) {
                defer { gate.signal() }
                let result: Data?
                do {
                    result = try endpoint.call(line, client: client)
                } catch LinkError.offline {
                    active.enter()
                    Task.detached {
                        defer { active.leave() }
                        let value = await MCP.process(line, client: client) { _ in
                            [
                                "error": "offline",
                                "detail": "Open SayGo and enable the local service in Settings > AI tool access.",
                            ]
                        }
                        if let value { output.sync { emit(value) } }
                    }
                    return
                } catch {
                    if let id = (try? JSONDecoder().decode(JSON.self, from: line))?["id"] {
                        result = MCP.error(id, -32000, "Connection lost. Check task history before retrying.").bytes
                    } else {
                        result = MCP.error(.null, -32700, "Parse error").bytes
                    }
                }
                if let result { output.sync { emit(result) } }
            }
        }
        var buffer = [UInt8](repeating: 0, count: 8192)
        var line = Data()
        var tooLong = false
        while true {
            let n = Darwin.read(STDIN_FILENO, &buffer, buffer.count)
            if n == -1 && errno == EINTR { continue }
            if n <= 0 { break }
            for byte in buffer.prefix(n) {
                if byte == 10 {
                    if tooLong {
                        output.sync { emit(MCP.error(.null, -32600, "Request too large").bytes) }
                    } else if !line.isEmpty {
                        respond(line)
                    }
                    line.removeAll(keepingCapacity: true)
                    tooLong = false
                } else if line.count >= MCP.limit {
                    tooLong = true
                } else {
                    line.append(byte)
                }
            }
        }
        if !tooLong && !line.isEmpty { respond(line) }
        active.wait()
    }
}
