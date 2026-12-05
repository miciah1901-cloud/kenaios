#!/usr/bin/bash
# Runs every Kenai test suite (used by CI before the image is built).
set -uo pipefail
cd "$(dirname "$0")/.."
rc=0
for t in tests/test-bootctl.sh tests/test-certmule.sh tests/test-rehearsal.sh tests/test-health.sh tests/test-notice.sh; do echo "== $t"; bash "$t" | tail -n1 || rc=1; done
for t in tests/test-confirm.py tests/test-steam-art.py tests/test-assistant.py; do echo "== $t"; python3 "$t" 2>/dev/null | tail -n1 || rc=1; done
echo "== syntax"
for f in files/system/usr/bin/kenai-switch files/system/usr/libexec/kenai/kenai-bootctl \
         files/system/usr/libexec/kenai/kenai-certmule-install files/system/usr/libexec/kenai/kenai-health \
         files/system/usr/libexec/kenai/kenai-notice install-local.sh tools/*.sh tests/*.sh; do
  bash -n "$f" || { echo "syntax error: $f"; rc=1; }
done
python3 -m py_compile files/system/usr/libexec/kenai/kenai-confirm files/system/usr/libexec/kenai/kenai-steam-art files/system/usr/libexec/kenai/kenai-ai || rc=1
sh -n tools/rehearsal/init || rc=1
if command -v shellcheck >/dev/null; then
  # bash files only (kenai-confirm / kenai-steam-art are Python)
  shellcheck -S error files/system/usr/bin/kenai-switch files/system/usr/libexec/kenai/kenai-bootctl \
    files/system/usr/libexec/kenai/kenai-certmule-install files/system/usr/libexec/kenai/kenai-health \
    files/system/usr/libexec/kenai/kenai-notice install-local.sh tools/*.sh || rc=1
fi
find . -name __pycache__ -type d -exec rm -rf {} + 2>/dev/null
[[ $rc -eq 0 ]] && echo "ALL PASSED" || echo "FAILURES"
exit $rc
