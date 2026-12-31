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


def exercise_skin_faults(binary, signal):
    # [P1-1] Verify real CCWorker emits automaticStopped=True on skin UU restore fail & skin pause restore fail.
    for mode, extra in (
        ("uu", {"CC_FIXTURE_SKIN_ENABLE": "1", "CC_FIXTURE_SKIN_RESTORE_FAIL": "1"}),
        ("pause", {"CC_FIXTURE_SKIN_ENABLE": "1", "CC_FIXTURE_SKIN_PAUSE_FAIL": "1"}),
    ):
        if signal.exists():
            signal.unlink()
        env = dict(os.environ, CC_FIXTURE_UU=str(signal), **extra)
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

            try:
                assert receive("ready")["ok"]
                assert call("activate", "trial", backend="skin", mode="full", size=40)["ok"]
                assert call("confirm", "active")["ok"]
                if mode == "uu":
                    signal.touch()
                    err = receive("error")
                    assert not err["ok"] and err.get("automaticStopped") is True, err
                else:
                    err = call("pause", "error")
                    assert not err["ok"] and err.get("automaticStopped") is True, err
                sel = call("select-role", "selection", role="normal", seq=7)
                assert sel["role"] == "normal" and sel["seq"] == 7
            finally:
                worker.stdin.close()
                assert worker.wait(timeout=15) == 0
    # [E] Verify queued vs applied deferred selection with monotonic seq over real CCWorker IPC.
    for fail_defer in (False, True):
        if signal.exists():
            signal.unlink()
        done_flag = signal.parent / ("defer_done_" + ("fail" if fail_defer else "ok"))
        if done_flag.exists():
            done_flag.unlink()
        extra = {"CC_FIXTURE_SKIN_ENABLE": "1", "CC_FIXTURE_SKIN_DEFER_DONE": str(done_flag)}
        if fail_defer:
            extra["CC_FIXTURE_SKIN_DEFER_FAIL"] = "1"
        env = dict(os.environ, CC_FIXTURE_UU=str(signal), **extra)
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

            try:
                assert receive("ready")["ok"]
                assert call("activate", "trial", backend="skin", mode="full", size=40)["ok"]
                q = call("select-role", "selection", role="text", seq=42)
                assert q["ok"] and q["queued"] and not q["applied"] and q["seq"] == 42 and q["appliedRole"] == "auto", q
                # [R3-E] Worker itself MUST reject confirm while select-role is still queued and keep trial!
                cd = call("confirm", "confirm-deferred")
                assert not cd["ok"] and cd["queued"], cd
                done_flag.touch()
                fin = receive("selection")
                assert fin["seq"] == 42 and not fin["queued"], fin
                if fail_defer:
                    assert not fin["ok"] and not fin["applied"] and fin["appliedRole"] == "auto", fin
                else:
                    assert fin["ok"] and fin["applied"] and fin["appliedRole"] == "text", fin
                    assert call("confirm", "active")["ok"]
            finally:
                worker.stdin.close()
                assert worker.wait(timeout=15) == 0
    # [R3-E] Deferred first activation in Secure Input MUST reject confirm until applied!
    done_start = signal.parent / "defer_start_done"
    if done_start.exists():
        done_start.unlink()
    env_start = dict(os.environ, CC_FIXTURE_UU=str(signal), CC_FIXTURE_SKIN_ENABLE="1",
                     CC_FIXTURE_SKIN_DEFER_START="1", CC_FIXTURE_SKIN_DEFER_DONE=str(done_start))
    with subprocess.Popen([binary, "--worker"], stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                          bufsize=0, env=env_start) as worker:
        def receive(event):
            assert select.select([worker.stdout], [], [], 15)[0], f"timeout awaiting {event}"
            data = json.loads(worker.stdout.readline())
            assert data["event"] == event, data
            return data

        def call(cmd, event=None, **kwargs):
            worker.stdin.write((json.dumps(dict(cmd=cmd, **kwargs)) + "\n").encode())
            return receive(event or cmd)

        try:
            assert receive("ready")["ok"]
            tr = call("activate", "trial", backend="skin", mode="full", size=40, role="text", seq=1)
            assert tr["ok"] and tr["queued"] and not tr["applied"] and tr["appliedRole"] == "auto" and tr.get("seq") == 1, tr
            cd = call("confirm", "confirm-deferred")
            assert not cd["ok"] and cd["queued"], cd
            # [R4 P1-4] Release deferred activation while immediately submitting link(seq=2):
            # initial text completion MUST preserve seq=1 so CCApp never confuses it with link(seq=2)!
            done_start.touch()
            worker.stdin.write((json.dumps(dict(cmd="select-role", role="link", seq=2)) + "\n").encode())
            fin = receive("selection")
            assert fin["ok"] and fin["applied"] and not fin["queued"] and fin["appliedRole"] == "text" and fin.get("seq") == 1, fin
            sel2 = receive("selection")
            assert sel2["ok"] and sel2.get("seq") == 2 and sel2["role"] == "link", sel2
            if sel2["queued"]:
                sel2 = receive("selection")
            assert sel2["ok"] and sel2["applied"] and not sel2["queued"] and sel2["appliedRole"] == "link" and sel2.get("seq") == 2, sel2
            assert call("confirm", "active")["ok"]
        finally:
            worker.stdin.close()
            assert worker.wait(timeout=15) == 0
    # [R3-B] restore / stop failure MUST include automaticStopped=True on restored event!
    for cmd_name in ("restore", "stop"):
        env_cmd = dict(os.environ, CC_FIXTURE_UU=str(signal), CC_FIXTURE_SKIN_ENABLE="1",
                       CC_FIXTURE_SKIN_RESTORE_ON_CMD_FAIL="1")
        with subprocess.Popen([binary, "--worker"], stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                              bufsize=0, env=env_cmd) as worker:
            def receive(event):
                assert select.select([worker.stdout], [], [], 15)[0], f"timeout awaiting {event}"
                data = json.loads(worker.stdout.readline())
                assert data["event"] == event, data
                return data

            def call(cmd, event=None, **kwargs):
                worker.stdin.write((json.dumps(dict(cmd=cmd, **kwargs)) + "\n").encode())
                return receive(event or cmd)

            try:
                assert receive("ready")["ok"]
                assert call("activate", "trial", backend="skin", mode="full", size=40)["ok"]
                assert call("confirm", "active")["ok"]
                res = call(cmd_name, "restored")
                assert not res["ok"] and res.get("automaticStopped") is True, res
            finally:
                worker.stdin.close()
                assert worker.wait(timeout=15) == 0
    print("PASS skin UU/pause/restore/stop automaticStopped & worker confirm-deferred guards")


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
            exercise_skin_faults(binary, signal)


if __name__ == "__main__":
    main()
