#!/usr/bin/env python3
"""Runs the real agent on a real Mac against a fake site, with its own config
and state, and checks what reaches the wire. Nothing leaves this machine."""
import http.server, json, os, pathlib, signal, subprocess, sys, tempfile, threading, time

BIN = str(pathlib.Path(__file__).resolve().parents[2] / "bin/desk-agent")
got, auth = [], set()

class Site(http.server.BaseHTTPRequestHandler):
    def do_POST(self):
        got.extend(json.loads(self.rfile.read(int(self.headers["Content-Length"])))["samples"])
        auth.add(self.headers["Authorization"])
        self.send_response(200); self.end_headers(); self.wfile.write(b'{"ok":true}')
    def log_message(self, *a): pass

def wait(what, test, secs=12):
    end = time.time() + secs
    while time.time() < end:
        if test(): print("ok  ", what); return
        time.sleep(0.1)
    print("FAIL", what, "| last:", json.dumps(got[-1:])); failed.append(what)

failed = []
srv = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Site)
threading.Thread(target=srv.serve_forever, daemon=True).start()
# A short path: unix socket names on macOS are limited to 104 characters.
with tempfile.TemporaryDirectory(dir="/tmp") as d:
    env = dict(os.environ, XDG_CONFIG_HOME=d + "/c", XDG_STATE_HOME=d + "/s", XDG_DATA_HOME=d + "/d", DESK_AGENT_KEY="test-key")
    env.pop("XDG_RUNTIME_DIR", None)
    os.makedirs(d + "/c/desk-agent"); os.makedirs(d + "/smoke-repo/.git")
    pathlib.Path(d + "/c/desk-agent/config.toml").write_text(
        f'endpoint = "http://127.0.0.1:{srv.server_port}/"\ninterval_s = 5\nidle_interval_s = 5\nupload_every_s = 0\npush_mode = "realtime"\n')
    p = subprocess.Popen([BIN, "run"], env=env, stderr=subprocess.PIPE, text=True)
    run = lambda *a, **k: subprocess.run([BIN, *a], env=env, capture_output=True, text=True, **k)
    last = lambda: got[-1] if got else {}
    try:
        wait("a sample arrives with the key", lambda: got and auth == {"Bearer test-key"})
        wait("idle time", lambda: "idleS" in last())
        wait("load", lambda: last().get("sys", {}).get("totalGB", 0) > 0 and last()["sys"]["agentMB"] > 0)
        hook = json.dumps({"session_id": "x", "cwd": d + "/smoke-repo", "hook_event_name": "UserPromptSubmit", "prompt": "SECRET-PROMPT"})
        run("hook", "start", input=hook)
        wait("Claude Code working", lambda: last().get("claude") is True)
        run("hook", "stop", input=hook)
        wait("Claude Code stopped", lambda: last().get("claude") is False)
        rep = d + "/s/desk-agent/run/safari/report.json"  # what the Safari extension writes
        pathlib.Path(rep + ".new").write_text('{"b":"safari","h":"www.youtube.com","yt":true}'); os.rename(rep + ".new", rep)
        wait("YouTube, no title", lambda: last().get("media", {}).get("source") == "youtube" and "title" not in last()["media"])
        n = len(got); run("pause")
        wait("pausing says not active", lambda: len(got) > n and got[-1] == {"t": got[-1]["t"], "active": False})
        n = len(got); time.sleep(6)
        print("ok   silent while paused") if len(got) == n else failed.append("sent while paused")
        run("resume"); wait("resumes", lambda: len(got) > n)
        wire = json.dumps(got)
        for bad in ("SECRET-PROMPT", d, os.path.expanduser("~")):
            if bad in wire: failed.append("leaked " + bad)
        print("apps seen:", {s["app"]["name"] for s in got if "app" in s}, "| sample keys:", sorted({k for s in got for k in s}))
    finally:
        p.send_signal(signal.SIGTERM)
        try: p.wait(5); print("ok   stops cleanly")
        except subprocess.TimeoutExpired: p.kill(); failed.append("did not stop on SIGTERM")
        err = p.stderr.read()
        if failed: print(err)
sys.exit(bool(failed))
