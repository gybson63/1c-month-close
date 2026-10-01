#!/usr/bin/env python3
"""Мост stdio MCP к A2A JSON-RPC специалистов и заглушка карточки для сухого прогона."""

from __future__ import annotations

import argparse
import json
import os
import sys
import uuid
import urllib.error
import urllib.request
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
DEFAULT_PEERS = ROOT / "runs" / "current-peers.json"
TASKS: dict[str, dict] = {}
REPLY_TEXT = ""
STUB_NAME = "peresort"


def load_bridge_env() -> None:
    """MCP-ребёнок kbshff не наследует окружение харнеса, поэтому токен читается из .env."""
    path = ROOT / ".env"
    if not path.is_file():
        return
    wanted = {"A2A_TOKEN", "A2A_PEERS_FILE"}
    for raw in path.read_text(encoding="utf-8-sig").splitlines():
        line = raw.strip()
        if not line or line.startswith("#") or "=" not in line:
            continue
        key, value = line.split("=", 1)
        key = key.strip()
        if key not in wanted:
            continue
        value = value.strip()
        if len(value) >= 2 and value[0] == value[-1] and value[0] in {'"', "'"}:
            value = value[1:-1]
        if not os.environ.get(key, "").strip():
            os.environ[key] = value


def repo_peers_file() -> Path:
    env = os.environ.get("A2A_PEERS_FILE", "").strip()
    if env:
        return Path(env)
    return DEFAULT_PEERS


def load_peers(path: Path) -> list[dict]:
    data = json.loads(path.read_text(encoding="utf-8-sig"))
    peers = data.get("peers")
    if not isinstance(peers, list):
        raise PeerError("peers file has no peers array")
    return peers


class PeerError(Exception):
    pass


def find_peer(peers: list[dict], peer_id: str) -> dict:
    for peer in peers:
        if peer.get("id") == peer_id:
            if not peer.get("url"):
                raise PeerError(f"peer is not running: {peer_id}")
            return peer
    raise PeerError(f"unknown peer: {peer_id}")


def token() -> str:
    return os.environ.get("A2A_TOKEN", "").strip()


def http_json(method: str, url: str, payload: dict | None, timeout: float) -> dict:
    body = None if payload is None else json.dumps(payload).encode("utf-8")
    req = urllib.request.Request(url, data=body, method=method)
    req.add_header("Accept", "application/json")
    if body is not None:
        req.add_header("Content-Type", "application/json")
    secret = token()
    if secret:
        req.add_header("Authorization", f"Bearer {secret}")
    try:
        with urllib.request.urlopen(req, timeout=timeout) as resp:
            raw = resp.read().decode("utf-8")
    except urllib.error.HTTPError as err:
        detail = err.read().decode("utf-8", errors="replace")
        raise PeerError(f"HTTP {err.code} from {url}: {detail}") from err
    except urllib.error.URLError as err:
        raise PeerError(f"cannot reach {url}: {err.reason}") from err
    if not raw:
        return {}
    return json.loads(raw)


def message_text(message: dict | None) -> str:
    if not isinstance(message, dict):
        return ""
    parts = message.get("parts") or []
    chunks = []
    for part in parts:
        if isinstance(part, dict) and part.get("text"):
            chunks.append(str(part["text"]))
    return "\n".join(chunks).strip()


def task_text(result: dict) -> tuple[str, str]:
    task = result.get("task") if isinstance(result.get("task"), dict) else result
    if not isinstance(task, dict):
        raise PeerError("A2A result has no task")
    task_id = str(task.get("id") or "")
    status = task.get("status") if isinstance(task.get("status"), dict) else {}
    text = message_text(status.get("message"))
    if not text:
        history = task.get("history") or []
        if history:
            text = message_text(history[-1])
    return task_id, text


def send_task(peers: list[dict], peer_id: str, text: str, timeout: float) -> dict:
    peer = find_peer(peers, peer_id)
    base = str(peer["url"]).rstrip("/")
    payload = {
        "jsonrpc": "2.0",
        "id": 1,
        "method": "SendMessage",
        "params": {
            "message": {
                "messageId": f"m-{uuid.uuid4()}",
                "role": "ROLE_USER",
                "parts": [{"text": text}],
            }
        },
    }
    result = http_json("POST", f"{base}/jsonrpc", payload, timeout)
    if result.get("error"):
        raise PeerError(str(result["error"]))
    task_id, reply = task_text(result.get("result") or {})
    return {"peerId": peer_id, "taskId": task_id, "text": reply}


def get_task(peers: list[dict], peer_id: str, task_id: str, timeout: float) -> dict:
    peer = find_peer(peers, peer_id)
    base = str(peer["url"]).rstrip("/")
    payload = {
        "jsonrpc": "2.0",
        "id": 2,
        "method": "GetTask",
        "params": {"id": task_id},
    }
    result = http_json("POST", f"{base}/jsonrpc", payload, timeout)
    if result.get("error"):
        raise PeerError(str(result["error"]))
    found_id, reply = task_text(result.get("result") or {})
    return {"peerId": peer_id, "taskId": found_id or task_id, "text": reply}


def list_peers(peers: list[dict]) -> dict:
    items = []
    for peer in peers:
        items.append(
            {
                "id": peer.get("id"),
                "agent": peer.get("agent"),
                "url": peer.get("url"),
                "port": peer.get("port"),
                "hint": peer.get("hint", ""),
            }
        )
    return {"peers": items}


TOOLS = [
    {
        "name": "list_peers",
        "description": "Список специалистов из файла сверстников, который записал харнес.",
        "inputSchema": {"type": "object", "properties": {}, "additionalProperties": False},
    },
    {
        "name": "send_task",
        "description": "Текстовая задача специалисту по A2A SendMessage. peerId только из реестра.",
        "inputSchema": {
            "type": "object",
            "properties": {
                "peerId": {"type": "string"},
                "text": {"type": "string"},
            },
            "required": ["peerId", "text"],
            "additionalProperties": False,
        },
    },
    {
        "name": "get_task",
        "description": "Повторно прочитать текст задачи A2A.",
        "inputSchema": {
            "type": "object",
            "properties": {
                "peerId": {"type": "string"},
                "taskId": {"type": "string"},
            },
            "required": ["peerId", "taskId"],
            "additionalProperties": False,
        },
    },
]


def call_tool(name: str, arguments: dict, peers: list[dict], timeout: float) -> dict:
    if name == "list_peers":
        return list_peers(peers)
    if name == "send_task":
        return send_task(peers, str(arguments.get("peerId") or ""), str(arguments.get("text") or ""), timeout)
    if name == "get_task":
        return get_task(
            peers,
            str(arguments.get("peerId") or ""),
            str(arguments.get("taskId") or ""),
            timeout,
        )
    raise PeerError(f"unknown tool: {name}")


def timeout_sec() -> float:
    raw = os.environ.get("A2A_PEERS_TIMEOUT_SEC", "180").strip()
    try:
        return max(1.0, float(raw))
    except ValueError:
        return 180.0


def read_message() -> dict | None:
    while True:
        line = sys.stdin.buffer.readline()
        if line == b"":
            return None
        stripped = line.strip()
        if not stripped:
            continue
        return json.loads(stripped.decode("utf-8"))


def write_message(payload: dict) -> None:
    data = json.dumps(payload, ensure_ascii=False, separators=(",", ":")).encode("utf-8")
    sys.stdout.buffer.write(data + b"\n")
    sys.stdout.buffer.flush()


def tool_result(text: str, is_error: bool = False) -> dict:
    return {"content": [{"type": "text", "text": text}], "isError": is_error}


def serve_stdio() -> int:
    load_bridge_env()
    peers_path = repo_peers_file()
    while True:
        message = read_message()
        if message is None:
            return 0
        method = message.get("method")
        msg_id = message.get("id")
        if method == "notifications/initialized":
            continue
        if method == "initialize":
            write_message(
                {
                    "jsonrpc": "2.0",
                    "id": msg_id,
                    "result": {
                        "protocolVersion": "2024-11-05",
                        "capabilities": {"tools": {}},
                        "serverInfo": {"name": "a2a-peers", "version": "1"},
                    },
                }
            )
            continue
        if method == "tools/list":
            write_message({"jsonrpc": "2.0", "id": msg_id, "result": {"tools": TOOLS}})
            continue
        if method == "tools/call":
            params = message.get("params") or {}
            try:
                peers = load_peers(peers_path)
                result = call_tool(
                    str(params.get("name") or ""),
                    params.get("arguments") or {},
                    peers,
                    timeout_sec(),
                )
                text = json.dumps(result, ensure_ascii=False)
                write_message({"jsonrpc": "2.0", "id": msg_id, "result": tool_result(text)})
            except PeerError as err:
                write_message(
                    {
                        "jsonrpc": "2.0",
                        "id": msg_id,
                        "result": tool_result(str(err), True),
                    }
                )
            continue
        if msg_id is not None:
            write_message(
                {
                    "jsonrpc": "2.0",
                    "id": msg_id,
                    "error": {"code": -32601, "message": f"Method not found: {method}"},
                }
            )
    return 0


class StubHandler(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def log_message(self, fmt: str, *args) -> None:
        print(fmt % args, file=sys.stderr)

    def _send(self, code: int, payload: dict) -> None:
        data = json.dumps(payload, ensure_ascii=False).encode("utf-8")
        self.send_response(code)
        self.send_header("Content-Type", "application/json; charset=utf-8")
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def do_GET(self) -> None:  # noqa: N802
        path = self.path.split("?", 1)[0]
        if path != "/.well-known/agent-card.json":
            self._send(404, {"error": "not found"})
            return
        host = self.headers.get("Host", "127.0.0.1")
        base = f"http://{host}"
        self._send(
            200,
            {
                "name": STUB_NAME,
                "description": "dry-run stub",
                "supportedInterfaces": [{"url": f"{base}/jsonrpc", "protocolBinding": "JSONRPC"}],
                "defaultInputModes": ["text/plain"],
                "defaultOutputModes": ["text/plain"],
                "skills": [{"id": STUB_NAME, "name": STUB_NAME, "description": "stub"}],
            },
        )

    def do_POST(self) -> None:  # noqa: N802
        path = self.path.split("?", 1)[0]
        length = int(self.headers.get("Content-Length", "0"))
        raw = self.rfile.read(length).decode("utf-8") if length else "{}"
        if path != "/jsonrpc":
            self._send(404, {"error": "not found"})
            return
        try:
            body = json.loads(raw or "{}")
        except json.JSONDecodeError:
            self._send(400, {"jsonrpc": "2.0", "id": None, "error": {"code": -32700, "message": "parse error"}})
            return
        method = body.get("method")
        msg_id = body.get("id")
        if method == "SendMessage":
            task_id = f"stub-{uuid.uuid4()}"
            task = {
                "id": task_id,
                "status": {
                    "state": "TASK_STATE_COMPLETED",
                    "message": {
                        "messageId": f"r-{task_id}",
                        "role": "ROLE_AGENT",
                        "parts": [{"text": REPLY_TEXT}],
                    },
                },
            }
            TASKS[task_id] = task
            self._send(200, {"jsonrpc": "2.0", "id": msg_id, "result": task})
            return
        if method == "GetTask":
            task_id = str((body.get("params") or {}).get("id") or "")
            task = TASKS.get(task_id)
            if task is None:
                self._send(
                    200,
                    {
                        "jsonrpc": "2.0",
                        "id": msg_id,
                        "error": {"code": -32001, "message": "task not found"},
                    },
                )
                return
            self._send(200, {"jsonrpc": "2.0", "id": msg_id, "result": task})
            return
        self._send(
            200,
            {
                "jsonrpc": "2.0",
                "id": msg_id,
                "error": {"code": -32601, "message": f"Method not found: {method}"},
            },
        )


def serve_stub(port: int, reply_file: Path, name: str) -> int:
    global REPLY_TEXT, STUB_NAME
    STUB_NAME = name
    REPLY_TEXT = reply_file.read_text(encoding="utf-8-sig").strip()
    server = ThreadingHTTPServer(("127.0.0.1", port), StubHandler)
    print(f"stub listening on 127.0.0.1:{port}", file=sys.stderr)
    server.serve_forever()
    return 0


def self_test(peers_path: Path, reply_file: Path) -> int:
    peers = load_peers(peers_path)
    peresort = find_peer(peers, "peresort")
    card_url = str(peresort["url"]).rstrip("/") + "/.well-known/agent-card.json"
    card = http_json("GET", card_url, None, 10)
    if card.get("name") != "peresort":
        print(f"unexpected card: {card}", file=sys.stderr)
        return 5
    expected = reply_file.read_text(encoding="utf-8-sig").strip()
    sent = send_task(peers, "peresort", "dry-run peresort", 20)
    if sent["text"].strip() != expected:
        print("stub reply mismatch", file=sys.stderr)
        return 5
    if "status: found" not in sent["text"]:
        print("stub reply has no status", file=sys.stderr)
        return 5
    again = get_task(peers, "peresort", sent["taskId"], 20)
    if again["text"].strip() != expected:
        print("get_task mismatch", file=sys.stderr)
        return 5
    try:
        send_task(peers, "doc-fix", "must reject", 10)
    except PeerError as err:
        if "unknown peer" not in str(err):
            print(str(err), file=sys.stderr)
            return 4
    else:
        print("doc-fix was accepted", file=sys.stderr)
        return 4
    print("a2a-peers self-test OK")
    return 0


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--stub", action="store_true")
    parser.add_argument("--port", type=int, default=8791)
    parser.add_argument("--name", default="peresort")
    parser.add_argument("--reply", default="")
    parser.add_argument("--self-test", action="store_true")
    parser.add_argument("--peers", default="")
    args = parser.parse_args()
    if args.stub:
        if not args.reply:
            print("--reply is required", file=sys.stderr)
            return 2
        return serve_stub(args.port, Path(args.reply), args.name)
    if args.self_test:
        if not args.peers or not args.reply:
            print("--peers and --reply are required", file=sys.stderr)
            return 2
        return self_test(Path(args.peers), Path(args.reply))
    return serve_stdio()


if __name__ == "__main__":
    try:
        raise SystemExit(main())
    except KeyboardInterrupt:
        raise SystemExit(0)
