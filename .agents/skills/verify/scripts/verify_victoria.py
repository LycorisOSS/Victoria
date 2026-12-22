#!/usr/bin/env python3
#
# SPDX-FileCopyrightText: LycorisOSS
# SPDX-License-Identifier: Apache-2.0
#

import argparse
import json
import os
import shutil
import signal
import socket
import sqlite3
import subprocess
import sys
import time
import urllib.request
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parents[4]


def state_dir_for(run_id: str) -> Path:
    return Path(f"/tmp/victoria-verify-{run_id}")


def state_file_for(run_id: str) -> Path:
    return state_dir_for(run_id) / "state.json"


def load_state(run_id: str) -> dict:
    sf = state_file_for(run_id)
    if not sf.is_file():
        print(f"[ERROR] Missing state file: {sf}", file=sys.stderr)
        sys.exit(1)
    return json.loads(sf.read_text(encoding="utf-8"))


def find_free_port() -> int:
    with socket.socket(socket.AF_INET, socket.SOCK_STREAM) as s:
        s.bind(("127.0.0.1", 0))
        return int(s.getsockname()[1])


def pid_alive(pid: int) -> bool:
    try:
        os.kill(pid, 0)
        return True
    except OSError:
        return False


def ipc_roundtrip(
    host: str,
    port: int,
    auth_token: str,
    send_msgs: list[dict],
    expect_types: set[str],
    timeout: float,
) -> list[dict]:
    events: list[dict] = []
    deadline = time.monotonic() + timeout
    with socket.create_connection((host, port), timeout=min(timeout, 3.0)) as sock:
        sock.settimeout(0.25)

        def send(obj: dict) -> None:
            sock.sendall((json.dumps(obj) + "\n").encode("utf-8"))

        send(
            {
                "type": "client_hello",
                "client": "victoria-verify",
                "auth_token": auth_token,
            }
        )
        for msg in send_msgs:
            send(msg)

        remaining = set(expect_types)
        buf = bytearray()
        while time.monotonic() < deadline:
            while b"\n" not in buf:
                try:
                    chunk = sock.recv(4096)
                except socket.timeout:
                    chunk = b""
                    if not remaining or time.monotonic() >= deadline:
                        break
                    continue
                if not chunk:
                    break
                buf.extend(chunk)
            if b"\n" not in buf:
                if not remaining or time.monotonic() >= deadline:
                    break
                continue
            nl = buf.index(b"\n")
            line = bytes(buf[:nl]).decode("utf-8", "replace")
            del buf[: nl + 1]
            if not line.strip():
                continue
            try:
                ev = json.loads(line)
            except json.JSONDecodeError:
                continue
            events.append(ev)
            ev_type = ev.get("type")
            if ev_type == "auth_error":
                break
            if ev_type in remaining:
                remaining.discard(ev_type)
                if not remaining:
                    break
    return events


def cmd_launch(args: argparse.Namespace) -> int:
    run_id = args.run_id
    work_dir = state_dir_for(run_id)
    if work_dir.exists():
        print(f"[ERROR] State dir already exists: {work_dir}", file=sys.stderr)
        return 1

    daemon_bin = REPO_ROOT / "target" / "debug" / "victoria-daemon"
    if not daemon_bin.is_file():
        print(
            f"[ERROR] {daemon_bin} not found. Run: cargo build --manifest-path daemon/Cargo.toml",
            file=sys.stderr,
        )
        return 1

    work_dir.mkdir(parents=True, exist_ok=True)
    port = find_free_port()
    auth_token = f"verify-token-{run_id}"
    db_path = work_dir / "victoria.db"
    config_path = work_dir / "victoria.toml"
    daemon_log = work_dir / "daemon.log"
    brain_log = work_dir / "brain.log"

    config_path.write_text(
        f"""[daemon]
host = "127.0.0.1"
port = {port}
auth_token = "{auth_token}"

[brain]
db_path = "{db_path}"

[user]
name = "Alex"

[i18n]
default_language = "en"

[wake]
enabled = false

[speech]
tts_engine = "espeak"
language = "en"
""",
        encoding="utf-8",
    )

    daemon_out = open(daemon_log, "w", encoding="utf-8")
    brain_out = open(brain_log, "w", encoding="utf-8")

    daemon_proc = subprocess.Popen(
        [
            str(daemon_bin),
            "--config",
            str(config_path),
            "--port",
            str(port),
            "--auth-token",
            auth_token,
        ],
        cwd=str(REPO_ROOT),
        stdout=daemon_out,
        stderr=subprocess.STDOUT,
    )

    # Wait for daemon TCP port
    for _ in range(50):
        if daemon_proc.poll() is not None:
            print(
                f"[ERROR] victoria-daemon exited early; see {daemon_log}",
                file=sys.stderr,
            )
            return 1
        try:
            with socket.create_connection(("127.0.0.1", port), timeout=0.2):
                break
        except OSError:
            time.sleep(0.1)
    else:
        daemon_proc.terminate()
        print("[ERROR] Timed out waiting for victoria-daemon TCP port", file=sys.stderr)
        return 1

    env = os.environ.copy()
    env["PYTHONPATH"] = str(REPO_ROOT / "brain")
    env["VICTORIA_AUTH_TOKEN"] = auth_token
    env["PYTHONUNBUFFERED"] = "1"
    brain_proc = subprocess.Popen(
        [
            sys.executable,
            "-m",
            "victoria_brain.cli",
            "--config",
            str(config_path),
            "--lang",
            "en",
            "connect",
            "--host",
            "127.0.0.1",
            "--port",
            str(port),
        ],
        cwd=str(REPO_ROOT),
        env=env,
        stdout=brain_out,
        stderr=subprocess.STDOUT,
    )

    # Wait until brain responds to get_timers over IPC (proves DB + client ready)
    ready = False
    for _ in range(40):
        if brain_proc.poll() is not None:
            daemon_proc.terminate()
            print(
                f"[ERROR] victoria-brain exited early; see {brain_log}", file=sys.stderr
            )
            return 1
        evs = ipc_roundtrip(
            "127.0.0.1",
            port,
            auth_token,
            [{"type": "get_timers"}],
            {"timer_update"},
            timeout=1.0,
        )
        if any(e.get("type") == "timer_update" for e in evs):
            ready = True
            break
        time.sleep(0.25)

    if not ready:
        brain_proc.terminate()
        daemon_proc.terminate()
        print(
            "[ERROR] Timed out waiting for victoria-brain IPC readiness",
            file=sys.stderr,
        )
        return 1

    state = {
        "run_id": run_id,
        "host": "127.0.0.1",
        "port": port,
        "auth_token": auth_token,
        "work_dir": str(work_dir),
        "config_path": str(config_path),
        "db_path": str(db_path),
        "daemon_pid": daemon_proc.pid,
        "brain_pid": brain_proc.pid,
        "daemon_log": str(daemon_log),
        "brain_log": str(brain_log),
    }
    state_file_for(run_id).write_text(json.dumps(state, indent=2), encoding="utf-8")
    print(json.dumps(state, indent=2))
    return 0


def cmd_doctor(args: argparse.Namespace) -> int:
    st = load_state(args.run_id)
    if not pid_alive(st["daemon_pid"]) or not pid_alive(st["brain_pid"]):
        print("[FAIL] One or more processes are not running", file=sys.stderr)
        return 1
    if not Path(st["config_path"]).is_file() or not Path(st["db_path"]).is_file():
        print("[FAIL] Config or DB file missing", file=sys.stderr)
        return 1
    evs = ipc_roundtrip(
        st["host"],
        st["port"],
        st["auth_token"],
        [{"type": "ping"}],
        {"daemon_ready", "pong"},
        timeout=2.0,
    )
    types = [e.get("type") for e in evs]
    if "daemon_ready" not in types or "pong" not in types:
        print(f"[FAIL] Unexpected IPC doctor response: {evs}", file=sys.stderr)
        return 1
    print(
        f"[PASS] Victoria verify instance healthy: port={st['port']} daemon_pid={st['daemon_pid']} brain_pid={st['brain_pid']}"
    )
    return 0


def cmd_ipc(args: argparse.Namespace) -> int:
    st = load_state(args.run_id)
    send_msgs = [json.loads(s) for s in args.send]
    expect = set(args.expect or [])
    evs = ipc_roundtrip(
        st["host"],
        st["port"],
        st["auth_token"],
        send_msgs,
        expect,
        timeout=args.timeout,
    )
    result = {"sent": send_msgs, "received": evs}
    if args.evidence_dir:
        edir = Path(args.evidence_dir)
        edir.mkdir(parents=True, exist_ok=True)
        out = edir / f"{args.artifact_name}.json"
        out.write_text(json.dumps(result, indent=2), encoding="utf-8")
    print(json.dumps(result, indent=2))
    received_types = {e.get("type") for e in evs}
    if "auth_error" in received_types:
        return 1
    if expect and not expect.issubset(received_types):
        print(
            f"[FAIL] Missing expected IPC events: {sorted(expect - received_types)}",
            file=sys.stderr,
        )
        return 1
    return 0


def cmd_portal_check(args: argparse.Namespace) -> int:
    with urllib.request.urlopen(args.url, timeout=3.0) as resp:
        body = resp.read().decode("utf-8", "replace")
        status = resp.status
    if args.evidence_dir:
        edir = Path(args.evidence_dir)
        edir.mkdir(parents=True, exist_ok=True)
        (edir / "portal.html").write_text(body, encoding="utf-8")
    print(f"[INFO] HTTP {status} ({len(body)} bytes)")
    return 0 if status == 200 else 1


def cmd_db_dump(args: argparse.Namespace) -> int:
    st = load_state(args.run_id)
    conn = sqlite3.connect(st["db_path"])
    conn.row_factory = sqlite3.Row
    snapshot: dict[str, list[dict]] = {}
    for table in ("settings", "alarms", "conversation_history", "question_cache"):
        try:
            rows = conn.execute(f"SELECT * FROM {table}").fetchall()
            snapshot[table] = [dict(r) for r in rows]
        except sqlite3.Error as exc:
            snapshot[table] = [{"error": str(exc)}]
    conn.close()
    if args.evidence_dir:
        edir = Path(args.evidence_dir)
        edir.mkdir(parents=True, exist_ok=True)
        (edir / "db_snapshot.json").write_text(
            json.dumps(snapshot, indent=2), encoding="utf-8"
        )
    print(json.dumps(snapshot, indent=2))
    return 0


def cmd_cleanup(args: argparse.Namespace) -> int:
    st_file = state_file_for(args.run_id)
    if st_file.is_file():
        st = json.loads(st_file.read_text(encoding="utf-8"))
        for key in ("brain_pid", "daemon_pid"):
            pid = st.get(key)
            if isinstance(pid, int) and pid_alive(pid):
                try:
                    os.kill(pid, signal.SIGTERM)
                except OSError:
                    pass
        time.sleep(0.3)
        for key in ("brain_pid", "daemon_pid"):
            pid = st.get(key)
            if isinstance(pid, int) and pid_alive(pid):
                try:
                    os.kill(pid, signal.SIGKILL)
                except OSError:
                    pass
    work_dir = state_dir_for(args.run_id)
    if work_dir.exists():
        shutil.rmtree(work_dir, ignore_errors=True)
    print(f"[PASS] Cleaned up Victoria verify run {args.run_id}")
    return 0


def main() -> int:
    parser = argparse.ArgumentParser(description="Victoria verification harness")
    sub = parser.add_subparsers(dest="cmd", required=True)

    p_launch = sub.add_parser("launch")
    p_launch.add_argument("--run-id", required=True)

    p_doc = sub.add_parser("doctor")
    p_doc.add_argument("--run-id", required=True)

    p_ipc = sub.add_parser("ipc")
    p_ipc.add_argument("--run-id", required=True)
    p_ipc.add_argument("--send", action="append", required=True)
    p_ipc.add_argument("--expect", action="append", default=[])
    p_ipc.add_argument("--timeout", type=float, default=8.0)
    p_ipc.add_argument("--evidence-dir", default="")
    p_ipc.add_argument("--artifact-name", default="ipc_transcript")

    p_portal = sub.add_parser("portal-check")
    p_portal.add_argument("--url", required=True)
    p_portal.add_argument("--evidence-dir", default="")

    p_db = sub.add_parser("db-dump")
    p_db.add_argument("--run-id", required=True)
    p_db.add_argument("--evidence-dir", default="")

    p_clean = sub.add_parser("cleanup")
    p_clean.add_argument("--run-id", required=True)

    args = parser.parse_args()
    return {
        "launch": cmd_launch,
        "doctor": cmd_doctor,
        "ipc": cmd_ipc,
        "portal-check": cmd_portal_check,
        "db-dump": cmd_db_dump,
        "cleanup": cmd_cleanup,
    }[args.cmd](args)


if __name__ == "__main__":
    raise SystemExit(main())
