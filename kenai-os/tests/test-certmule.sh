#!/usr/bin/bash
# Tests kenai-certmule-install with fake mount/lsblk/efibootmgr/mokutil.
# Run: bash tests/test-certmule.sh
set -euo pipefail
cd "$(dirname "$0")/.."
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
mkdir -p "$T/bin" "$T/esp/EFI/fedora" "$T/state" "$T/dev/nvme0n1p1/EFI/fedora" "$T/dev/nvme1n1p1/EFI/fedora" "$T/dev/nvme2n1p1/EFI/Microsoft"
touch "$T/esp/EFI/fedora/shimx64.efi" "$T/dev/nvme0n1p1/EFI/fedora/shimx64.efi" "$T/dev/nvme1n1p1/EFI/fedora/shimx64.efi"
echo "certmule-v1" >"$T/cert.efi"
echo "2B:E9:91:AA:BB" >"$T/fpr"
S=files/system/usr/libexec/kenai/kenai-certmule-install
export LOG=$T/log FAKEDEV=$T/dev MOUNTED=$T/mounted TRUST=$T/trusted
: >"$LOG"; : >"$MOUNTED"

stub() { printf '#!/usr/bin/bash\n%s\n' "$2" >"$T/bin/$1"; chmod +x "$T/bin/$1"; }
stub mountpoint 'grep -qx "$2" "$MOUNTED"'
stub systemctl 'echo "reboot" >>"$LOG"'
stub mokutil '[[ -f $TRUST ]] && echo "SHA1 Fingerprint: 2b:e9:91:aa:bb" || echo "SHA1 Fingerprint: 00:11"'
# Booted from the Linux ESP on nvme1 (GUID beef...); nvme0 holds a LEFTOVER Fedora ESP
stub efibootmgr 'printf "BootCurrent: 0004\nBoot0003* Fedora\tHD(1,GPT,dead0000-0000-0000-0000-000000000000,0x800)/File(\\\\EFI\\\\fedora\\\\shimx64.efi)\nBoot0004* Fedora\tHD(1,GPT,BEEF0000-0000-0000-0000-000000000000,0x800)/File(\\\\EFI\\\\fedora\\\\shimx64.efi)\n"'
stub lsblk 'printf "/dev/nvme0n1p1 c12a7328-f81f-11d2-ba4b-00a0c93ec93b dead0000-0000-0000-0000-000000000000\n/dev/nvme1n1p1 c12a7328-f81f-11d2-ba4b-00a0c93ec93b beef0000-0000-0000-0000-000000000000\n/dev/nvme2n1p1 c12a7328-f81f-11d2-ba4b-00a0c93ec93b 1111aaaa-0000-0000-0000-000000000000\n"'
# fake mount: copies the "device" into the dir; umount copies it back
stub mount 'opts=""; [[ $1 == -o ]] && { opts=$2; shift 2; }
if [[ $opts == *remount* ]]; then echo "remount-rw $(cat "$1/.dev")" >>"$LOG"; exit 0; fi
d=$(basename "$1"); cp -a "$FAKEDEV/$d/." "$2/"; echo "$d" >"$2/.dev"; echo "mount $d $opts" >>"$LOG"'
stub umount 'd=$(cat "$1/.dev"); rm "$1/.dev"; cp -a "$1/." "$FAKEDEV/$d/"; find "$1" -mindepth 1 -delete'

export PATH="$T/bin:$PATH" KENAI_CERTMULE_SRC=$T/cert.efi KENAI_STATE_DIR=$T/state KENAI_FPR_FILE=$T/fpr
pass=0; fail=0
check() { if [[ $2 == "$3" ]]; then echo "PASS  $1"; pass=$((pass+1)); else echo "FAIL  $1 (got '$2', want '$3')"; fail=$((fail+1)); fi; }
reboots() { grep -c '^reboot' "$LOG" || true; }
run() { bash $S >/dev/null 2>&1 || true; }

# --- A: ESP already mounted at a candidate path
export KENAI_ESP_CANDIDATES=$T/esp; echo "$T/esp" >"$MOUNTED"
run
check "copies cert onto the mounted Linux ESP"        "$(cat "$T/esp/EFI/fedora/shim_certificate.efi")" "certmule-v1"
check "key not trusted yet -> reboot (try 1)"          "$(reboots)" "1"
check "status says pending"                            "$(cut -d: -f1 "$T/state/secureboot-status")" "pending"
run
check "still untrusted -> reboot (try 2)"              "$(reboots)" "2"
run
check "gives up after 2 tries: no reboot loop"         "$(reboots)" "2"
check "status reports the error"                       "$(cut -d: -f1 "$T/state/secureboot-status")" "error"
check "...and leaves a TV warning"                     "$(head -n1 "$T/state/notice")" "nvidia"
touch "$TRUST"; run
check "trusted -> no reboot, status ok"                "$(reboots)/$(cut -d: -f1 "$T/state/secureboot-status")" "2/ok"
check "try counter + TV warning cleared once trusted"  "$(ls "$T/state")" "secureboot-status"
before=$(stat -c %Y "$T/esp/EFI/fedora/shim_certificate.efi"); sleep 1; run
check "unchanged cert is NOT rewritten"                "$(stat -c %Y "$T/esp/EFI/fedora/shim_certificate.efi")" "$before"
rm "$T/esp/EFI/fedora/shim_certificate.efi"; rm -f "$TRUST"; run
check "deleted cert restored, and reboots since untrusted" "$(cat "$T/esp/EFI/fedora/shim_certificate.efi")/$(reboots)" "certmule-v1/3"

# --- B: nothing mounted: must pick the ESP we BOOTED from, not a leftover one
export KENAI_ESP_CANDIDATES=/nonexistent; : >"$MOUNTED"; : >"$LOG"; rm -f "$T/state/"*; touch "$TRUST"
run
check "booted ESP (nvme1) gets the cert"               "$(cat "$T/dev/nvme1n1p1/EFI/fedora/shim_certificate.efi" 2>/dev/null)" "certmule-v1"
check "leftover ESP (nvme0) untouched, never mounted"  "$(ls "$T/dev/nvme0n1p1/EFI/fedora")/$(grep -c 'mount nvme0' "$LOG" || true)" "shimx64.efi/0"
check "probe mounts read-only, remounts rw only on match" "$(grep -E '^(mount|remount)' "$LOG" | tr '\n' ' ')" "mount nvme1n1p1 ro remount-rw nvme1n1p1 "
check "Windows ESP never touched"                      "$(ls -A "$T/dev/nvme2n1p1")" "EFI"

# --- C: no Linux ESP anywhere
rm "$T/dev/nvme1n1p1/EFI/fedora/shimx64.efi"
if bash $S >/dev/null 2>&1; then r=ran; else r=refused; fi
check "no Linux ESP: fails loudly with status"         "$r/$(cut -d: -f1 "$T/state/secureboot-status")" "refused/error"

echo; echo "$pass passed, $fail failed"; [[ $fail -eq 0 ]]
