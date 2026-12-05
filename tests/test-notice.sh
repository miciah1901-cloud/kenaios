#!/usr/bin/bash
# Tests kenai-notice: shown once, right title, A opens the Assistant.
set -euo pipefail
cd "$(dirname "$0")/.."
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
export KENAI_NOTICE=$T/notice KENAI_ACK=$T/ack LOG=$T/log
printf '#!/usr/bin/bash\necho "screen $*" >>"$LOG"; exit ${RC:-1}\n' >"$T/confirm"
printf '#!/usr/bin/bash\necho assistant >>"$LOG"\n' >"$T/ai"; chmod +x "$T/confirm" "$T/ai"
export KENAI_CONFIRM=$T/confirm KENAI_AI=$T/ai
N=files/system/usr/libexec/kenai/kenai-notice
pass=0; fail=0
check() { if [[ $2 == "$3" ]]; then echo "PASS  $1"; pass=$((pass+1)); else echo "FAIL  $1 (got '$2', want '$3')"; fail=$((fail+1)); fi; }
run() { : >"$LOG"; RC=${1:-1} bash $N || true; }
run; check "no notice: nothing shown" "$(cat "$LOG")" ""
printf 'rolled-back\nThe last update failed to start twice.\n' >"$T/notice"
run 1; check "notice shown once, as a no-countdown screen with the right title" \
  "$(grep -c -- "--seconds 0 --title Kenai undid an update --body The last update failed to start twice. --primary Ask Assistant --secondary Dismiss" "$LOG")" "1"
run 1; check "B dismissed it: not shown again" "$(cat "$LOG")" ""
printf 'nvidia\nThe NVIDIA driver is not trusted.\n' >"$T/notice"
run 0; check "new notice shows; A opens Kenai Assistant" "$(grep -c "NVIDIA driver isn't trusted" "$LOG")/$(tail -n1 "$LOG")" "1/assistant"
run 0; check "...and isn't shown again" "$(cat "$LOG")" ""
echo; echo "$pass passed, $fail failed"; [[ $fail -eq 0 ]]
