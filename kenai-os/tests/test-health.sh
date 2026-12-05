#!/usr/bin/bash
# Tests kenai-health (auto-rollback + known-good pin) with fake rpm-ostree/ostree/pgrep.
set -euo pipefail
cd "$(dirname "$0")/.."
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
H=files/system/usr/libexec/kenai/kenai-health
export KENAI_STATE_DIR=$T/state LOG=$T/log DEPS=$T/deps PROCS=$T/procs WAIT_SECONDS=0 HEALTH_SLEEP=0
mkdir -p "$T/state" "$T/bin"
stub() { printf '#!/usr/bin/bash\n%s\n' "$2" >"$T/bin/$1"; chmod +x "$T/bin/$1"; }
stub rpm-ostree 'if [[ $1 == status ]]; then cat "$DEPS"; else echo "rpm-ostree $*" >>"$LOG"; fi'
stub ostree 'echo "ostree $*" >>"$LOG"'
stub systemctl 'echo "systemctl $*" >>"$LOG"'
stub pgrep 'grep -qx "$2" "$PROCS"'
export RPMOSTREE=$T/bin/rpm-ostree OSTREE=$T/bin/ostree SYSTEMCTL=$T/bin/systemctl PGREP=$T/bin/pgrep
deps() { # booted_index count pinned_csv
  python3 - "$@" >"$DEPS" <<'EOF'
import json,sys
b,n,p=int(sys.argv[1]),int(sys.argv[2]),sys.argv[3]
pins=[int(x) for x in p.split(",") if x]
print(json.dumps({"deployments":[{"checksum":f"c{i}","booted":i==b,"pinned":i in pins} for i in range(n)]}))
EOF
}
pass=0; fail=0
check() { if [[ $2 == "$3" ]]; then echo "PASS  $1"; pass=$((pass+1)); else echo "FAIL  $1 (got '$2', want '$3')"; fail=$((fail+1)); fi; }
run() { : >"$LOG"; bash $H >/dev/null 2>&1 || true; }
good() { mkdir -p "$T/nv"; export NVIDIA_SYS=$T/nv; echo gamescope >"$PROCS"; }
no_nvidia() { export NVIDIA_SYS=$T/missing; echo gamescope >"$PROCS"; }
no_session() { mkdir -p "$T/nv"; export NVIDIA_SYS=$T/nv; : >"$PROCS"; }

# --- healthy boot: pin it
deps 0 2 ""; good; run
check "healthy boot pins this version"                    "$(cat "$LOG")" "ostree admin pin 0"
check "remembered as last good"                           "$(cat "$T/state/health/last-good")" "c0"
deps 0 2 "1"; good; run
check "moves the pin: pins new, unpins old"               "$(tr '\n' ' ' <"$LOG")" "ostree admin pin 0 ostree admin pin --unpin 1 "
deps 0 2 "0"; good; run
check "already pinned: nothing rewritten"                   "$(cat "$LOG")" ""

# --- bad update: rolls back on the 2nd bad boot, not the 1st
deps 0 2 "1"; no_nvidia; run
check "1st bad boot: just counted, no rollback"           "$(cat "$LOG")" ""
run
check "2nd bad boot: roll back + reboot"                  "$(tr '\n' ' ' <"$LOG")" "rpm-ostree rollback systemctl reboot --no-block "
check "TV notice explains it (NVIDIA cause named)"        "$(head -n1 "$T/state/notice")/$(grep -c "NVIDIA driver didn't load" "$T/state/notice")" "rolled-back/1"
rm -f "$T/state/notice" "$T/state/health/"*.fails

deps 0 2 "1"; no_session; run; run
check "Gaming Mode not starting also triggers rollback"   "$(grep -c "rpm-ostree rollback" "$LOG")" "1"
check "...and the notice says Gaming Mode"                "$(grep -c "Gaming Mode didn't start" "$T/state/notice")" "1"
rm -f "$T/state/notice" "$T/state/health/"*.fails

# --- fresh install, nothing to go back to: warn, never loop
deps 0 1 ""; no_nvidia; run; run; run
check "only one version: never tries to roll back"        "$(grep -c rollback "$LOG" || true)" "0"
check "...shows a warning instead"                        "$(head -n1 "$T/state/notice")" "unhealthy"

# --- recovery clears the warning + failure count
deps 0 1 ""; good; run
check "next healthy boot clears warning + count"          "$(ls "$T/state/notice" 2>/dev/null; ls "$T/state/health" | grep -c fails || true)" "0"

# --- first boot NVIDIA key setup isn't judged
echo "pending: rebooting so shim loads the certificate (try 1/2)" >"$T/state/secureboot-status"
deps 0 2 ""; no_nvidia; run; run
check "first-boot key setup reboot isn't counted as failure" "$(ls "$T/state/health" | grep -c fails || true)" "0"
rm -f "$T/state/secureboot-status"

# --- a different version's failures don't leak
deps 0 2 ""; no_nvidia; run
deps 1 2 ""; no_nvidia; run
check "failures are counted per version"                  "$(grep -c "rpm-ostree rollback" "$LOG" || true)" "0"

echo; echo "$pass passed, $fail failed"; [[ $fail -eq 0 ]]
