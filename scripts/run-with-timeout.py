#!/usr/bin/env python3
import os
import signal
import subprocess
import sys


def main() -> int:
    if len(sys.argv) < 4 or sys.argv[2] != "--":
        print("usage: run-with-timeout.py SECONDS -- COMMAND [ARG...]", file=sys.stderr)
        return 2

    timeout = float(sys.argv[1])
    command = sys.argv[3:]
    proc = subprocess.Popen(command, start_new_session=True)

    try:
        return proc.wait(timeout=timeout)
    except subprocess.TimeoutExpired:
        try:
            os.killpg(proc.pid, signal.SIGTERM)
        except ProcessLookupError:
            pass

        try:
            proc.wait(timeout=10)
        except subprocess.TimeoutExpired:
            try:
                os.killpg(proc.pid, signal.SIGKILL)
            except ProcessLookupError:
                pass
            proc.wait()

        return 124


if __name__ == "__main__":
    raise SystemExit(main())
