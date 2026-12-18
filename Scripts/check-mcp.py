"""Exercise the packaged stdio transport without handing a task to Skydive."""

import argparse
import json
import math
import os
import pathlib
import select
import subprocess
import tempfile
import time
import uuid


def require(value, message):
    if not value:
        raise RuntimeError(message)


def exercise(cli, client, offline, preview, samples, modern):
    env = dict(os.environ)
    env.pop("SAYGO_SOCKET_DIR", None)
    with tempfile.TemporaryDirectory(prefix="vf-check-", dir="/tmp") as folder:
        if offline:
            env["SAYGO_SOCKET_DIR"] = folder
        started = time.perf_counter()
        proc = subprocess.Popen(
            [str(cli), "mcp", "--client", client],
            env=env, stdin=subprocess.PIPE, stdout=subprocess.PIPE, bufsize=0
        )
        sequence = 0

        def rpc(method, params=None, notification=False):
            nonlocal sequence
            payload = {"jsonrpc": "2.0", "method": method, "params": dict(params or {})}
            if modern:
                payload["params"]["_meta"] = {
                    "io.modelcontextprotocol/protocolVersion": "2026-07-28",
                    "io.modelcontextprotocol/clientInfo": {"name": "saygo-check", "version": "1"},
                    "io.modelcontextprotocol/clientCapabilities": {},
                }
            if not notification:
                sequence += 1
                payload["id"] = sequence
            proc.stdin.write(json.dumps(payload).encode() + b"\n")
            if notification:
                return
            ready, _, _ = select.select([proc.stdout], [], [], 8)
            require(ready, f"{method} timed out")
            reply = json.loads(proc.stdout.readline(131072))
            require(reply.get("id") == sequence and "result" in reply, f"Unexpected {method} reply")
            result = reply["result"]
            if modern:
                require(result.get("resultType") == "complete", "Expected a complete result")
                if method in ("server/discover", "tools/list"):
                    require(result.get("cacheScope") == "private" and result.get("ttlMs", -1) >= 0,
                            "Missing private directory caching hints")
                else:
                    require("ttlMs" not in result and "cacheScope" not in result, "Unexpected cached status")
            return result

        def call(name, arguments=None):
            result = rpc("tools/call", {"name": name, "arguments": arguments or {}})
            data = result.get("structuredContent")
            require(data and json.loads(result["content"][0]["text"]) == data, "Two result formats disagree")
            require(bool(result.get("isError")) == ("error" in data), "Unexpected MCP error flag")
            return data

        try:
            if modern:
                hello = rpc("server/discover")
                require("2026-07-28" in hello["supportedVersions"], "Modern protocol unavailable")
                info = hello["_meta"]["io.modelcontextprotocol/serverInfo"]
            else:
                hello = rpc("initialize", {"protocolVersion": "2025-11-25", "capabilities": {},
                                           "clientInfo": {"name": "saygo-check", "version": "1"}})
                info = hello["serverInfo"]
                rpc("notifications/initialized", notification=True)
            startup = (time.perf_counter() - started) * 1000
            require(info["name"] == "saygo", "Unexpected server")
            tools = rpc("tools/list")["tools"]
            names = {item["name"] for item in tools}
            required = {"saygo_health", "skydive_submit", "skydive_status",
                        "skydive_wait", "skydive_watch", "skydive_result", "skydive_cancel"}
            require(names == required and len(tools) == len(required), "Unexpected tool inventory")
            health = call("saygo_health")
            if offline:
                require(health.get("error") == "offline", "Expected the isolated offline response")
                print(f"{client} offline handshake + {len(tools)} tools + recovery guidance OK")
                return
            require(health.get("ready") and health.get("transport") == "unix", "Start SayGo and enable the service")
            require(info["version"] == health["version"], "Mismatched helper and app versions")
            timings = []
            for _ in range(samples):
                begin = time.perf_counter_ns()
                require(call("saygo_health").get("ready"), "Health failed")
                timings.append((time.perf_counter_ns() - begin) / 1_000_000)
            timings.sort()
            print(f"{client} {len(tools)} tools, startup={startup:.2f} ms, "
                  f"health n={samples} p50={timings[(samples - 1) // 2]:.3f} ms "
                  f"p95={timings[math.ceil(samples * 0.95) - 1]:.3f} ms")
            if preview:
                args = {"mode": "preview", "instruction": "SayGo 本机连接检测", "requestKey": uuid.uuid4().hex}
                first = call("skydive_submit", args)
                task = {"taskId": first["taskId"]}
                again = call("skydive_submit", args)
                require(again["taskId"] == task["taskId"], "Duplicate preview created a new task")
                for name in ("skydive_status", "skydive_wait", "skydive_result", "skydive_cancel"):
                    evidence = call(name, task)
                    require(evidence.get("source") == client and evidence.get("mode") == "preview", name)
                    require(evidence.get("status") == "preview" and evidence.get("evidence") == "validation_only", name)
                    require(evidence.get("terminal") and not evidence.get("verified") and evidence.get("timeline"), name)
                print(f"{client} preview, deduplication, wait, result and terminal cancellation OK")
        finally:
            proc.stdin.close()
            try:
                require(proc.wait(timeout=5) == 0, "Unexpected helper exit")
            except subprocess.TimeoutExpired:
                proc.terminate()
                proc.wait(timeout=5)
                raise
            finally:
                proc.stdout.close()


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("helper", type=pathlib.Path, nargs="?",
                        default=pathlib.Path("/Applications/SayGo.app/Contents/Helpers/saygoctl"))
    parser.add_argument("--client", choices=["codex", "claude-code", "workbench", "local"], default="local")
    parser.add_argument("--samples", type=int, default=80)
    parser.add_argument("--modern", action="store_true", help="Verify the 2026-07-28 discovery and cache contract")
    modes = parser.add_mutually_exclusive_group()
    modes.add_argument("--offline", action="store_true", help="Use an isolated empty socket directory")
    modes.add_argument("--preview", action="store_true", help="Add one in-memory local preview and verify its receipt")
    options = parser.parse_args()
    if not 1 <= options.samples <= 1000:
        parser.error("samples must be between 1 and 1000")
    exercise(options.helper.resolve(), options.client, options.offline, options.preview, options.samples, options.modern)
