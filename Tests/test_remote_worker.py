"""Run the real worker protocol against counter-only backends. Build the app first."""
import argparse
import json
import os
from pathlib import Path
import platform
import select
import subprocess
import tempfile
import time

ROOT = Path(__file__).resolve().parents[1]
OBJ = ROOT / "build" / platform.machine()
ACTIVATE = dict(backend="native", mode="smooth", size=32)


def exercise(binary, signal, live, fail=False):
    env = dict(os.environ, CC_FIXTURE_UU=str(signal))
    if fail:
        env["CC_FIXTURE_RESTORE_FAIL"] = "1"
    with subprocess.Popen([binary, "--worker"], stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                          bufsize=0, env=env) as worker:
        def receive(event):
            assert select.select([worker.stdout], [], [], 15)[0], f"timeout awaiting {event}"
            data = json.loads(worker.stdout.readline())
            assert data["event"] == event, data
            return data

        def call(cmd, event=None, **kwargs):
            worker.stdin.write((json.dumps(dict(cmd=cmd, **kwargs)) + "\n").encode())
            return receive(event or cmd)

        def wait_for(reason):
            deadline = time.monotonic() + 4
            while time.monotonic() < deadline:
                state = call("status")
                if state["remoteReason"] == reason:
                    return state
                time.sleep(.05)
            raise AssertionError(state)

        try:
            assert receive("ready")["ok"]
            if not live:
                signal.touch()
            for backend in ("skin", "native"):
                reply = call("activate", "deferred", **dict(ACTIVATE, backend=backend))
                assert not reply["ok"] and reply["reason"] == "uu-remote"
                assert not call("status")["running"]
            assert call("status")["applies"] == 0
            assert not call("reapply", "reapplied")["reapplied"]
            assert call("restore", "restored")["ok"]
            assert call("status")["remoteReason"] == ""
            if live:
                print("PASS live UU signal deferred both backends, no cursor calls linked")
                return
            signal.unlink()
            assert call("activate", "trial", **ACTIVATE)["ok"]
            assert call("confirm", "active")["ok"]
            signal.touch()
            if fail:
                result = receive("error")
                assert not result["ok"] and result["automaticStopped"]
                signal.unlink()
                state = call("status")
                assert not state["running"] and state["applies"] == 1
                print("PASS failed restore stops automatic registration")
                return
            state = wait_for("uu-remote")
            assert not state["running"] and state["restores"] == 1
            assert call("ping", "remote", reportRemote=True)["reason"] == "uu-remote"
            for _ in range(4):
                assert not call("reapply", "reapplied")["reapplied"]
            assert not call("resume", "paused")["paused"]
            signal.unlink()
            state = wait_for("")
            assert state["running"] and (state["mode"], state["size"]) == ("smooth", 32)
            assert (state["applies"], state["restores"], state["reapplies"]) == (2, 1, 0)
            signal.touch()
            wait_for("uu-remote")
            assert call("pause", "paused")["paused"]
            signal.unlink()
            state = wait_for("")
            assert state["paused"] and not state["running"] and state["applies"] == 2
            assert call("restore", "restored")["ok"]
            assert call("activate", "trial", **ACTIVATE)["ok"]
            signal.touch()
            assert receive("deferred")["reason"] == "uu-remote"
            assert not call("confirm", "deferred")["ok"]
            signal.unlink()
            assert call("ping", "remote", reportRemote=True)["reason"] == ""
            state = call("status")
            assert not state["running"] and state["applies"] == 3 and state["restores"] == 3
            print("PASS mid-session handoff, no refresh during UU, resume, pause, trial cancellation")
        finally:
            worker.stdin.close()
            assert worker.wait(timeout=15) == 0


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--observe-live-uu", action="store_true",
                        help="Expect a live UU display assertion. Never connects to UU.")
    live = parser.parse_args().observe_live_uu
    with tempfile.TemporaryDirectory(dir=ROOT / "build") as directory:
        binary = Path(directory) / "WorkerProbe"
        signal = Path(directory) / "fixture"
        sources = [ROOT / "Tests/test_remote_worker.m", OBJ / "CCWorker.o", OBJ / "CCSafety.o"]
        if live:
            sources += ["-DOBSERVE_LIVE_UU", OBJ / "CCRemoteActivity.o"]
        subprocess.run(["xcrun", "clang", "-fobjc-arc", "-Wall", "-Wextra", "-Werror",
                        "-I", ROOT / "Sources", *sources, "-framework", "Cocoa",
                        "-framework", "IOKit", "-lproc", "-o", binary], check=True)
        exercise(binary, signal, live)
        if not live:
            exercise(binary, signal, live, fail=True)


if __name__ == "__main__":
    main()
