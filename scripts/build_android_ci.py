"""Build Android with bounded backoff for transient artifact-download failures."""
from collections import deque
import re
import subprocess
import sys
import time


def build(mode, *, execute=None, sleep=time.sleep):
    execute = execute or run_flutter
    for attempt in range(4):
        code, output = execute(['flutter', 'build', 'apk', f'--{mode}'])
        if code == 0:
            return 0
        # A compiler, signing, missing artifact or configuration failure must
        # fail immediately. A generic Flutter network warning is insufficient.
        transient = re.search(
            r'Received status code (?:429|502|503|504)\b|'
            r'Could not (?:GET|HEAD) [^\n]+(?:Read timed out|Connection timed out|Connection reset)',
            output, re.IGNORECASE)
        if not transient or attempt == 3:
            return code
        delay = 30 * 2 ** attempt
        print(f'Transient artifact download failure. Retrying in {delay}s '
              f'(attempt {attempt + 2}/4).', flush=True)
        sleep(delay)
    raise AssertionError('Unreachable retry state')


def run_flutter(command):
    # Keep logs live, but retain only a bounded tail for failure classification.
    lines = deque(maxlen=4000)
    with subprocess.Popen(command, stdout=subprocess.PIPE,
                          stderr=subprocess.STDOUT, text=True,
                          encoding='utf-8', errors='replace') as process:
        for line in process.stdout:
            print(line, end='', flush=True)
            lines.append(line)
        return process.wait(), ''.join(lines)


if __name__ == '__main__':
    if len(sys.argv) != 2 or sys.argv[1] not in ('debug', 'release'):
        raise SystemExit('Usage: build_android_ci.py debug|release')
    raise SystemExit(build(sys.argv[1]))
