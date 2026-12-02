#!/bin/bash
set -euo pipefail
source_directory="$(cd "$(dirname "$0")" && pwd)"
test_directory="$(mktemp -d /private/tmp/PCRecordingSaveSandbox.XXXXXX)"
trap 'rm -rf "$test_directory"' EXIT
mkdir -p "$test_directory/owned" "$test_directory/destination"
/usr/bin/xcrun --sdk macosx clang -fobjc-arc -fmodules \
    -fmodules-cache-path="$test_directory/owned/modules" -Wall -Wextra -Werror \
    -framework Foundation "$source_directory/ClapperRecordingSave.m" \
    "$source_directory/RecordingSaveSandboxTests.m" -o "$test_directory/owned/RecordingSaveSandboxTests"
python3 - "$test_directory" <<'PY'
from pathlib import Path
import os, subprocess, sys, tempfile
root = Path(sys.argv[1]).resolve()
owned, external = root/'owned', root/'destination'
source, selected, redirected = owned/'source.mp4', external/'selected.mp4', external/'redirected.mp4'
protected = external/'unselected-existing.mp4'
system_temporary = Path(tempfile.gettempdir()).resolve()
assert not external.is_relative_to(system_temporary), 'External fixture must not inherit the temporary-directory grant'
existing = {'replace', 'changed-before-save', 'race-existing', 'stage-failure', 'replace-denied', 'redirect'}
cases = ['new', 'replace', 'changed-before-save', 'race-new', 'race-existing', 'stage-failure', 'write-denied', 'replace-denied', 'source-empty', 'symlink', 'redirect']
for case in cases:
    for path in (selected, redirected, protected):
        path.unlink(missing_ok=True)
    source.write_bytes(b'' if case == 'source-empty' else b'completed-recording-fixture')
    if case in existing:
        selected.write_bytes(b'prior-user-document')
    if case == 'symlink':
        protected.write_bytes(b'protected-unselected-document')
        selected.symlink_to(protected)
    if case == 'redirect':
        redirected.write_bytes(b'provider-redirected-document')
    # Same effective restriction as a chosen FILE, plus the app's own working
    # and system replacement directories. The destination's parent is NOT writable.
    profile = f'(version 1)(allow default)(deny file-write*)(allow file-write* (subpath "{owned}"))(allow file-write* (subpath "{system_temporary}"))'
    if case not in {'write-denied', 'replace-denied'}:
        profile += f'(allow file-write* (literal "{selected}"))'
    if case == 'redirect':
        profile += f'(allow file-write* (literal "{redirected}"))'
    command = ['/usr/bin/sandbox-exec', '-p', profile, str(owned/'RecordingSaveSandboxTests'), case, str(source), str(selected), str(redirected)]
    result = subprocess.run(command, capture_output=True, text=True, timeout=20)
    if result.stdout:
        print(result.stdout, end='')
    if result.returncode:
        print(result.stderr, file=sys.stderr)
        raise SystemExit(f'File-only sandbox test failed: {case} (exit {result.returncode})')
    if case == 'symlink':
        assert protected.read_bytes() == b'protected-unselected-document'
print('Production recording saver: file-only grants, replacement, races, failures and accessor redirect PASS')
PY
