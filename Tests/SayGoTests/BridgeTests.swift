import Foundation
import SayGoCore
import SayGoLink
import XCTest

@testable import SayGo

private actor Runs {
    private var ids: [UUID] = []
    var count: Int { ids.count }
    func record(_ id: UUID) { ids.append(id) }
}

final class BridgeTests: XCTestCase {
    private func submit(_ key: String, _ task: String = "打开计算器", mode: String = "send", wait: Int = 0) -> ToolRequest {
        ToolRequest(
            name: "skydive_submit",
            arguments: [
                "instruction": .string(task), "mode": .string(mode),
                "requestKey": .string(key), "waitMs": .number(Int64(wait)),
            ], client: "codex")
    }

    @MainActor func testApprovalAndRepeatProtection() async throws {
        let runs = Runs()
        let place = "/tmp/vf-" + UUID().uuidString
        let endpoint = LocalEndpoint(folder: place)
        let center = TaskCenter { order, event in
            await runs.record(order.id)
            await event(.submitted, "submitted")
            return TaskResult(.verified, "opened", "foreground_transition")
        }
        center.configure(.confirm, endpoint: endpoint)
        XCTAssertTrue(center.online)
        let waiting = await center.call(submit("one"))
        XCTAssertEqual(waiting["status"], "approval")
        let ticket = try XCTUnwrap(center.current)
        let duplicate = await center.call(submit("one"))
        XCTAssertEqual(duplicate["taskId"], waiting["taskId"])
        let conflict = await center.call(submit("one", "隐藏窗口"))
        XCTAssertEqual(conflict["error"], "request_key_conflict")
        let before = await runs.count
        XCTAssertEqual(before, 0)
        center.approve(ticket)
        center.approve(ticket)
        let repeated = await center.call(submit("one", wait: 500))
        XCTAssertEqual(repeated["status"], "verified")
        XCTAssertEqual(repeated["evidence"], "foreground_transition")
        let after = await runs.count
        XCTAssertEqual(after, 1)
        let denied = await center.call(
            .init(name: "skydive_status", arguments: ["taskId": .string(ticket.id.uuidString)], client: "local"))
        XCTAssertEqual(denied["error"], "not_found")
        center.shutdown()
        try FileManager.default.removeItem(atPath: place)
    }

    @MainActor func testCancellationAndInvalidInputs() async throws {
        let place = "/tmp/vf-" + UUID().uuidString
        let center = TaskCenter { _, _ in
            try await Task.sleep(for: .seconds(20))
            return .init(.failed, "should cancel", "test")
        }
        center.configure(.direct, endpoint: .init(folder: place))
        for request in [
            submit("invalid", ""), submit("invalid", "a\u{202e}b"), submit("invalid", "abc", mode: "go"),
            submit("x", wait: 21000), submit("unsafe/path"), submit("big", String(repeating: "x", count: 1801)),
        ] {
            let response = await center.call(request)
            XCTAssertEqual(response["error"], "invalid_arguments")
        }
        let first = await center.call(submit("first"))
        let second = await center.call(submit("second"))
        XCTAssertEqual(second["status"], "queued")
        for issued in [second, first] {
            let args: [String: JSON] = ["taskId": try XCTUnwrap(issued["taskId"])]
            _ = await center.call(.init(name: "skydive_cancel", arguments: args, client: "codex"))
            let res = await center.call(
                .init(name: "skydive_wait", arguments: args.merging(["waitMs": 1000]) { a, _ in a }, client: "codex"))
            XCTAssertEqual(res["status"], "cancelled")
            XCTAssertEqual(res["verified"], false)
        }
        XCTAssertNil(center.active)
        center.shutdown()
        try FileManager.default.removeItem(atPath: place)
    }

    @MainActor func testInactiveDesktopAndPolicyChanges() async throws {
        let place = "/tmp/vf-" + UUID().uuidString
        let center = TaskCenter { _, _ in
            XCTFail("A withdrawn approval must not launch Skydive")
            return .init(.failed, "", "test")
        }
        center.configure(.confirm, endpoint: .init(folder: place))
        let first = await center.call(submit("inactive"))
        let ticket = try XCTUnwrap(center.current)
        XCTAssertEqual(first["status"], "approval")
        center.setSuspended(true)
        center.approve(ticket)
        let rejected = await center.call(submit("blocked"))
        XCTAssertEqual(rejected["error"], "session_suspended")
        let withdrawn = await center.call(submit("inactive"))
        XCTAssertEqual(withdrawn["evidence"], "session_suspended")
        let safe = await center.call(submit("preview", mode: "preview"))
        XCTAssertEqual(safe["status"], "preview")
        center.setSuspended(false)
        let newRequest = await center.call(submit("policy"))
        XCTAssertEqual(newRequest["status"], "approval")
        center.configure(.direct)
        let after = await center.call(submit("policy"))
        XCTAssertEqual(after["evidence"], "withdrawn")
        XCTAssertEqual(center.pending, 0)
        center.shutdown()
        try FileManager.default.removeItem(atPath: place)
    }

    @MainActor func testReadOnlyInspectionRespectsSessionAndDefaults() async throws {
        let path = "/tmp/vf-" + UUID().uuidString
        let center = TaskCenter { _, _ in
            XCTFail("Inspection must not submit tasks")
            return .init(.failed, "", "")
        }
        center.configure(.confirm, endpoint: .init(folder: path))
        center.setSuspended(true)
        let normal = await center.call(.init(name: "saygo_health", arguments: [:], client: "codex"))
        XCTAssertNil(normal["handoff"])
        let invalid = await center.call(.init(name: "saygo_health", arguments: ["inspectHandoff": 1], client: "codex"))
        XCTAssertEqual(invalid["error"], "invalid_arguments")
        let details = await center.call(.init(name: "saygo_health", arguments: ["inspectHandoff": true], client: "codex"))
        XCTAssertEqual(details["handoff"]?["state"], "suspended")
        XCTAssertTrue(center.tickets.isEmpty)
        center.shutdown()
        try FileManager.default.removeItem(atPath: path)
    }

    func testInstructionIsHandedOverUnchanged() throws {
        for mode in ["send", "draft"] {
            let order = DesktopOrder(id: UUID(), input: try TaskInput(submit("a", mode: mode)), textOnWake: true)
            XCTAssertEqual(order.command, "打开计算器")
        }
    }

    func testWireAndOverload() async throws {
        let handler: @Sendable (ToolRequest) async -> JSON = { _ in ["ready": true] }
        let initCall: JSON = [
            "id": 1, "method": "initialize", "jsonrpc": "2.0", "params": ["protocolVersion": "2025-06-18"],
        ]
        let list: JSON = ["id": "two", "method": "tools/list", "jsonrpc": "2.0"]
        let discover: JSON = ["id": "d", "method": "server/discover", "jsonrpc": "2.0"]
        let future: JSON = [
            "id": 3, "method": "tools/list", "jsonrpc": "2.0",
            "params": ["_meta": ["io.modelcontextprotocol/protocolVersion": "2036-11-02"]],
        ]
        let notice: JSON = ["method": "notifications/initialized", "jsonrpc": "2.0"]
        let huge = Data(String(repeating: "[", count: 2000).utf8)
        let unknown: JSON = ["id": 5, "method": "tools/call", "jsonrpc": "2.0", "params": ["name": "run_shell"]]
        for payload in [initCall.bytes, list.bytes, huge, unknown.bytes, discover.bytes, future.bytes] {
            let data = await MCP.process(payload, client: "codex", run: handler)
            let entry = try JSONDecoder().decode(JSON.self, from: XCTUnwrap(data))
            if payload == initCall.bytes { XCTAssertEqual(entry["result"]?["protocolVersion"], "2025-06-18") }
            if payload == list.bytes { XCTAssertEqual(entry["result"]?["tools"], .list(MCP.tools)) }
            if payload == discover.bytes {
                XCTAssertEqual(entry["result"]?["_meta"]?["io.modelcontextprotocol/serverInfo"]?["name"], "saygo")
                XCTAssertEqual(entry["result"]?["supportedVersions"], .list(([MCP.modern] + MCP.supported).map(JSON.string)))
            }
            if payload == future.bytes { XCTAssertEqual(entry["error"]?["code"], -32022) }
            if payload == huge || payload == unknown.bytes { XCTAssertNotNil(entry["error"]) }
        }
        let reply = await MCP.process(notice.bytes, client: "codex", run: handler)
        XCTAssertNil(reply)
        XCTAssertEqual(MCP.tools.count, 7)
    }

    func testModernClientDiscoveryAndResultCaching() async throws {
        let meta: JSON = [
            "io.modelcontextprotocol/protocolVersion": "2026-07-28",
            "io.modelcontextprotocol/clientInfo": ["name": "claude-code", "version": "test"],
            "io.modelcontextprotocol/clientCapabilities": .object([:]),
        ]
        for method in ["server/discover", "tools/list", "tools/call", "ping"] {
            var params = ["_meta": meta]
            if method == "tools/call" { params["name"] = "saygo_health" }
            let message: JSON = ["id": 0, "jsonrpc": "2.0", "method": .string(method), "params": .object(params)]
            let bytes = await MCP.process(message.bytes, client: "claude-code") { _ in ["ready": true] }
            let envelope = try JSONDecoder().decode(JSON.self, from: XCTUnwrap(bytes))
            let result = try XCTUnwrap(envelope["result"])
            XCTAssertEqual(envelope["id"], 0)
            XCTAssertEqual(result["resultType"], "complete", method)
            if method == "server/discover" || method == "tools/list" {
                XCTAssertGreaterThanOrEqual(try XCTUnwrap(result["ttlMs"]?.integer), 0)
                XCTAssertEqual(result["cacheScope"], "private")
            } else {
                XCTAssertNil(result["ttlMs"])
                XCTAssertNil(result["cacheScope"])
            }
            if method == "tools/call" { XCTAssertEqual(result["structuredContent"]?["ready"], true) }
        }
        let legacy: JSON = ["id": 1, "jsonrpc": "2.0", "method": "tools/list"]
        let data = await MCP.process(legacy.bytes, client: "codex") { _ in ["ready": true] }
        let value = try JSONDecoder().decode(JSON.self, from: XCTUnwrap(data))
        XCTAssertNil(value["result"]?["cacheScope"])
        XCTAssertEqual(value["result"]?["tools"], .list(MCP.tools))
    }

    @MainActor func testLocalTransportAndClient() async throws {
        let tmp = "/tmp/vf-" + UUID().uuidString
        let endpoint = LocalEndpoint(folder: tmp)
        let center = TaskCenter { _, _ in throw HandoffFault.permission }
        center.configure(.confirm, endpoint: endpoint)
        XCTAssertTrue(center.online)
        let perms = try FileManager.default.attributesOfItem(atPath: endpoint.path)[.posixPermissions] as? NSNumber
        XCTAssertEqual(perms?.intValue, 0o600)
        XCTAssertThrowsError(try ControlSocket(at: endpoint) { _ in .null })
        let request = MCP.request(submit("dry", mode: "preview")).bytes
        let received = try await Task.detached {
            try endpoint.call(request, client: "codex")
        }.value
        let decoded = try JSONDecoder().decode(JSON.self, from: XCTUnwrap(received))
        XCTAssertEqual(decoded["result"]?["structuredContent"]?["status"], "preview")
        XCTAssertFalse(String(decoding: try XCTUnwrap(received), as: UTF8.self).contains("打开计算器"))
        let testHealth = MCP.request(.init(name: "saygo_health", arguments: [:], client: "codex")).bytes
        let times = try await Task.detached {
            var samples: [Int] = []
            for _ in 0..<80 {
                let start = ContinuousClock.now
                guard let data = try endpoint.call(testHealth, client: "codex"),
                    try JSONDecoder().decode(JSON.self, from: data)["result"]?["structuredContent"]?["ready"] == true
                else { throw LinkError.io }
                let d = start.duration(to: .now).components
                samples.append(Int(d.seconds * 1_000_000 + d.attoseconds / 1_000_000_000_000))
            }
            return samples.sorted()
        }.value
        print("Local health 80 calls p50=\(times[39]) us p95=\(times[75]) us")
        XCTAssertLessThan(times[75], 500_000)
        if let cli = ProcessInfo.processInfo.environment["SAYGO_CLI"] {
            let output = try await Task.detached {
                let task = Process()
                task.executableURL = URL(fileURLWithPath: cli)
                task.environment = ["SAYGO_SOCKET_DIR": tmp]
                task.arguments = ["mcp", "--client", "codex"]
                let input = Pipe()
                let output = Pipe()
                task.standardInput = input
                task.standardOutput = output
                try task.run()
                for item in [request, testHealth] { try input.fileHandleForWriting.write(contentsOf: item + Data([10])) }
                try input.fileHandleForWriting.close()
                let result = try output.fileHandleForReading.readToEnd()
                task.waitUntilExit()
                guard task.terminationStatus == 0, let result else { throw LinkError.io }
                return result
            }.value
            let lines = try output.split(separator: 10).map { try JSONDecoder().decode(JSON.self, from: Data($0)) }
            XCTAssertEqual(lines.count, 2)
            XCTAssertTrue(lines.contains { $0["result"]?["structuredContent"]?["status"] == "preview" })
            XCTAssertTrue(lines.contains { $0["result"]?["structuredContent"]?["ready"] == true })
        }
        center.configure(.disabled, endpoint: endpoint)
        XCTAssertFalse(center.online)
        try FileManager.default.removeItem(atPath: tmp)
    }
}
