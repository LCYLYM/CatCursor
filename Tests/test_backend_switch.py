"""Opt-in cross-engine check against WindowServer, without exiting the worker."""
import argparse
import json
import subprocess
import time

import test_skin_live as live


def snapshot():
    data = subprocess.check_output([live.BINARY, "--inspect-cursors"], timeout=20)
    return json.loads(data)["slots"]


def assert_no_overlay(number, stage):
    observed = live.inspect(number)
    assert not observed["skinWindows"], f"{stage}: previous skin window still onscreen"
    assert observed["systemCursorVisible"], f"{stage}: no visible system cursor"


def run():
    assert live.inspect()["systemCursorVisible"], "Start with a visible system cursor"
    before = snapshot()
    worker = live.Worker()
    try:
        for repeat in range(2):
            state = worker.activate(role="normal")
            live.live(state)
            number = state["windowNumber"]
            assert worker.call(cmd="pause")["ok"]
            assert_no_overlay(number, "paused")
            assert worker.call(cmd="resume")["ok"]
            live.live(worker.status())
            trial = worker.call(cmd="activate", backend="native", mode="smooth", size=32)
            assert trial["event"] == "trial" and trial["ok"], trial.get("message")
            assert_no_overlay(number, "native trial")
            assert worker.call(cmd="confirm")["event"] == "active"
            time.sleep(0.2)
            assert_no_overlay(number, "native confirmed")
            assert worker.status()["backend"] == "native"
            assert worker.call(cmd="restore")["ok"]
            assert_no_overlay(number, "restore")
            assert before == snapshot(), "Native pixels or geometry changed"
            print("PASS skin/pause/resume/native/restore", repeat + 1, flush=True)
        assert worker.call(cmd="stop")["ok"]
    finally:
        worker.close()


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("--allow-cursor-changes", action="store_true", required=True)
    parser.parse_args()
    run()
