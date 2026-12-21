import json
import os
import pathlib
import queue
import subprocess
import sys
import tempfile
import threading


with tempfile.TemporaryDirectory() as directory:
    root = pathlib.Path(directory).resolve()
    fixture = root / "sample.txt"
    fixture.write_text("PUBLIC_FIXTURE rollback checklist\n", encoding="utf-8")
    stage = "start server"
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

        def assert_schema(value, schema, path="$"):
            if not isinstance(schema, dict):
                return
            if isinstance(value, dict):
                for key in schema.get("required", []):
                    assert key in value, f"{path} missing required key {key}"
                for key, child in schema.get("properties", {}).items():
                    if key in value:
                        assert_schema(value[key], child, f"{path}.{key}")
            elif isinstance(value, list) and isinstance(schema.get("items"), dict):
                for index, item in enumerate(value):
                    assert_schema(item, schema["items"], f"{path}[{index}]")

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
                try:
                    line = lines.get(timeout=60)
                except queue.Empty as error:
                    raise RuntimeError(f"No response to {method} within 60 seconds") from error
                if line is None:
                    raise RuntimeError("MCP stdout closed before the response")
                response = json.loads(line)
                if response.get("id") == request_id:
                    return response["result"]

        try:
            stage = "initialize"
            send("initialize", {
                "protocolVersion": "2025-11-25",
                "capabilities": {},
                "clientInfo": {"name": "release-smoke", "version": "1"},
            }, 1)
            send("notifications/initialized")
            stage = "list tools"
            tools = send("tools/list", {}, 2)
            assert [tool["name"] for tool in tools["tools"]] == ["search_documents"]
            output_schema = tools["tools"][0].get("outputSchema")
            stage = "search fixture"
            result = send("tools/call", {
                "name": "search_documents",
                "arguments": {"root": str(root), "query": "rollback AND checklist"},
            }, 3)
            assert not result.get("isError"), result
            data = result["structuredContent"]
            assert data["status"] == "Completed", data
            if output_schema:
                assert_schema(data, output_schema)
            assert data["matchedFiles"] == 1, data
            assert pathlib.Path(data["results"][0]["path"]).samefile(fixture), data
            assert data["results"][0]["matches"][0]["line"] == 1, data
            assert "PUBLIC_FIXTURE" not in json.dumps(result), result
            print("MCP initialize, tools/list, tools/call, and result privacy passed")
        except Exception as error:
            if os.environ.get("GITHUB_ACTIONS") == "true":
                print(f"::error title=MCP smoke test::{stage} failed ({type(error).__name__})", flush=True)
            raise
        finally:
            if server.poll() is None:
                server.kill()
            server.wait()
