"""Opt-in integration checks against the current user's real WindowServer."""
import argparse
import json
import pathlib
import select
import subprocess
import time


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument('--allow-cursor-changes', action='store_true')
    parser.add_argument('--app', type=pathlib.Path, required=True)
    parser.add_argument('--output', type=pathlib.Path, required=True)
    args = parser.parse_args()
    if not args.allow_cursor_changes:
        parser.error('This test briefly changes cursors and restores them; explicitly opt in.')
    binary = args.app.resolve() / 'Contents/MacOS/CatCursor'

    def inspect():
        return json.loads(subprocess.check_output([str(binary), '--inspect-cursors'], timeout=15))['slots']

    before = inspect()
    results = []
    worker = subprocess.Popen([str(binary), '--worker-native'], stdin=subprocess.PIPE,
                              stdout=subprocess.PIPE, text=True, bufsize=1)

    def send(command):
        worker.stdin.write(json.dumps(command) + '\n')
        worker.stdin.flush()

    def receive():
        if not select.select([worker.stdout], [], [], 15)[0]:
            raise TimeoutError('worker response deadline')
        line = worker.stdout.readline()
        if not line:
            raise RuntimeError('worker exited before result')
        return json.loads(line)

    try:
        ready = receive()
        assert ready['event'] == 'ready' and ready['ok'], ready
        for mode in ['static', 'compatible', 'smooth', 'full']:
            for size in [24, 32, 48]:
                send({'cmd': 'ping'})
                send({'cmd': 'activate', 'mode': mode, 'size': size})
                result = receive()
                if result['event'] == 'trial':
                    send({'cmd': 'restore'})
                    restored = receive()
                    assert restored['ok'], restored
                else:
                    assert result['event'] == 'error', result
                    assert result.get('result') == 3 or result.get('code') == 'native-frame-limit', result
                after = inspect()
                same = before == after
                assert same, 'Independent cursor image/geometry snapshot changed after recovery'
                results.append({'mode': mode, 'size': size, 'result': result,
                                'independentRestoreSnapshotEqual': same})
                print(mode, size, result['event'], 'restored pixels verified', flush=True)
        send({'cmd': 'stop'})
        stopped = receive()
        assert stopped['ok'], stopped
    finally:
        worker.stdin.close()
        worker.wait(timeout=30)
    args.output.parent.mkdir(parents=True, exist_ok=True)
    args.output.write_text(json.dumps({'cases': results, 'restoration': 'PASS',
                                      'nativeSkin': 'PASS' if all(r['result']['ok'] for r in results if r['mode'] != 'full') else 'BLOCKED'},
                                     ensure_ascii=False, indent=2) + '\n')


if __name__ == '__main__':
    main()
