import json
import pathlib
import queue
import subprocess
import sys
import tempfile
import threading


with tempfile.TemporaryDirectory() as directory:
    root = pathlib.Path(directory)
    fixture = root / "sample.txt"
    fixture.write_text("PUBLIC_FIXTURE rollback checklist\n", encoding="utf-8")
    with subprocess.Popen(
        [sys.argv[1]], stdin=subprocess.PIPE, stdout=subprocess.PIPE,
        text=True, encoding="utf-8", cwd=root,
    ) as server:
        lines = queue.Queue()

        def read_output():
            for line in server.stdout:
                lines.put(line)
            lines.put(None)

        threading.Thread(target=read_output, daemon=True).start()

        def send(method, params=None, request_id=None):
            message = {"jsonrpc": "2.0", "method": method}
            if params is not None:
                message["params"] = params
            if request_id is not None:
                message["id"] = request_id
            server.stdin.write(json.dumps(message) + "\n")
            server.stdin.flush()
            if request_id is None:
                return None
            while True:
                line = lines.get(timeout=20)
                if line is None:
                    raise RuntimeError("MCP stdout closed before the response")
                response = json.loads(line)
                if response.get("id") == request_id:
                    return response["result"]

        try:
            send("initialize", {
                "protocolVersion": "2025-11-25",
                "capabilities": {},
                "clientInfo": {"name": "release-smoke", "version": "1"},
            }, 1)
            send("notifications/initialized")
            tools = send("tools/list", {}, 2)
            assert [tool["name"] for tool in tools["tools"]] == ["search_documents"]
            result = send("tools/call", {
                "name": "search_documents",
                "arguments": {"root": str(root), "query": "rollback AND checklist"},
            }, 3)
            assert not result.get("isError"), result
            data = result["structuredContent"]
            assert data["status"] == "Completed", data
            assert data["matchedFiles"] == 1, data
            assert pathlib.Path(data["results"][0]["path"]) == fixture, data
            assert data["results"][0]["matches"][0]["line"] == 1, data
            assert "PUBLIC_FIXTURE" not in json.dumps(result), result
            print("MCP initialize, tools/list, tools/call, and result privacy passed")
        finally:
            server.kill()
