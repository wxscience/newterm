#!/usr/bin/python3
"""Exercise CodexProvider over stdio with a local stand-in and no account."""
import json
from pathlib import Path
import subprocess
import sys
import tempfile


def server():
    assert sys.argv[1:4] == ["app-server", "--listen", "stdio://"]
    assert 'web_search="disabled"' in sys.argv
    assert 'sandbox_mode="read-only"' in sys.argv
    flags = {sys.argv[i+1]: False for i, arg in enumerate(sys.argv) if arg == "--disable"}
    assert {"shell_tool", "hooks", "unified_exec", "apps", "plugins"} <= flags.keys()
    enabled = "mcp_servers.example.enabled=false" not in sys.argv

    def send(**message):
        print(json.dumps(message), flush=True)

    turns = 0
    for line in sys.stdin:
        rpc = json.loads(line)
        method = rpc.get("method")
        params = rpc.get("params", {})
        if method == "initialized":
            continue
        if method == "initialize":
            result = {}
        elif method == "config/read":
            result = {"config": {"features": flags, "sandbox_mode": "read-only",
                                 "web_search": "disabled",
                                 "mcp_servers": {"example": {"enabled": enabled}}}}
        else:
            # Until verified, even the account query must be withheld.
            assert not enabled
            if method == "account/read":
                result = {"account": {"type": "test"}}
            elif method == "model/list":
                result = {"data": [{"model": "test", "isDefault": True}]}
            elif method == "thread/start":
                assert params["ephemeral"] and params["sandbox"] == "read-only"
                assert params["approvalPolicy"] == "never"
                result = {"thread": {"id": "local"}, "sandbox": {"type": "readOnly"}}
            elif method == "turn/start":
                assert params["threadId"] == "local"
                assert params["sandboxPolicy"] == {"type": "readOnly", "networkAccess": False}
                turns += 1
                question = json.loads(params["input"][0]["text"])
                if turns == 1:
                    assert set(question) == {"question", "recent_terminal_output"}
                    assert "permission denied" in question["recent_terminal_output"]
                    answer = {"answer": "Inspect the permissions.", "command": "ls -l ./build.sh"}
                else:
                    assert turns == 2 and set(question) == {"question"}
                    answer = {"answer": "build.sh", "command": ""}
                turn = str(turns)
                send(id=rpc["id"], result={"turn": {"id": turn}})
                send(method="item/completed", params={
                    "threadId": "local", "turnId": turn,
                    "item": {"type": "agentMessage", "text": json.dumps(answer)}})
                send(method="turn/completed", params={
                    "threadId": "local", "turn": {"id": turn, "status": "completed"}})
                continue
            else:
                raise ValueError("Unexpected request")
        send(id=rpc["id"], result=result)


def check():
    root = Path(__file__).resolve().parents[1]
    with tempfile.TemporaryDirectory() as temp:
        binary = Path(temp) / "check"
        subprocess.run(["swiftc", "-parse-as-library", "Sources/NewTerm/ChatSession.swift",
                        "Sources/NewTerm/CodexProvider.swift", "Scripts/CheckCodex.swift",
                        "-o", binary], cwd=root, check=True)
        fake = str(Path(__file__).resolve())
        env = dict(PATH="/usr/bin:/bin", HOME=temp, CFFIXED_USER_HOME=temp, CODEX_HOME=temp,
                   NEWTERM_CODEX_PATH=fake, TMPDIR=temp)
        subprocess.run([binary, "--fixture", fake], cwd=temp, env=env, check=True, timeout=30)
        print("PASS: local app-server handshake, external tools disabled, two turns, context on/off")


if __name__ == "__main__":
    if sys.argv[1:2] == ["app-server"]:
        server()
    else:
        check()
