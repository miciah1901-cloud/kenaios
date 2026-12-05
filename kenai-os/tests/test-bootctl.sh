#!/usr/bin/bash
# Tests kenai-bootctl against a fake efibootmgr. Run: bash tests/test-bootctl.sh
set -euo pipefail
cd "$(dirname "$0")/.."
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
export STATE=$T/order LOG=$T/log FAKE_ENTRIES=$T/entries CUR=$T/current
B=files/system/usr/libexec/kenai/kenai-bootctl

# Fake efibootmgr: entries + BootCurrent come from files; -o/-n are logged.
cat >"$T/efibootmgr" <<'EOF'
#!/usr/bin/bash
Q=
while [[ $# -gt 0 ]]; do case $1 in
  -o) echo "$2" >"$STATE"; echo "write-order $2" >>"$LOG"; shift 2;;
  -n) echo "next=$2" >>"$LOG"; shift 2;;
  -q) Q=1; shift;;
  *) shift;; esac; done
[[ -n $Q ]] && exit 0
echo "BootCurrent: $(cat "$CUR")"
[[ -s $STATE ]] && echo "BootOrder: $(cat "$STATE")"
cat "$FAKE_ENTRIES"
EOF
chmod +x "$T/efibootmgr"
export EFIBOOTMGR=$T/efibootmgr KENAI_TEST=1

std_entries() {
  printf '%s\n' \
    'Boot0000* Windows Boot Manager	HD(1,GPT,aaaa)/File(\EFI\Microsoft\Boot\bootmgfw.efi)' \
    'Boot0001* UEFI: PXE IPv4 Realtek	PciRoot(0x0)' \
    'Boot0002* Fedora	HD(1,GPT,bbbb)/File(\EFI\fedora\shimx64.efi)' >"$FAKE_ENTRIES"
}
pass=0; fail=0
check() { if [[ $2 == "$3" ]]; then echo "PASS  $1"; pass=$((pass+1)); else echo "FAIL  $1 (got '$2', want '$3')"; fail=$((fail+1)); fi; }
writes() { grep -c '^write-order' "$LOG" || true; }
reset() { std_entries; echo "${1:-0000,0001,0002}" >"$STATE"; echo "${2:-0002}" >"$CUR"; : >"$LOG"; }

reset
bash $B claim-linux;  check "claim-linux moves Linux first"            "$(cat "$STATE")" "0002,0000,0001"
: >"$LOG"; bash $B claim-linux
check "already first: NO firmware write (protects NVRAM)"              "$(writes)" "0"
bash $B to-windows;   check "to-windows moves Windows first"           "$(cat "$STATE")" "0000,0002,0001"
check "to-windows sets one-shot BootNext=Windows"                       "$(grep -c next=0000 "$LOG")" "1"
bash $B claim-linux;  check "next Linux boot reclaims default"          "$(cat "$STATE")" "0002,0000,0001"
out=$(bash $B status)
check "status finds Linux + Windows" "$(grep -cE 'Linux entry: +0002|Windows entry: +0000' <<<"$out")" "2"

# Leftover entry from an old install listed FIRST; we booted from 0004
reset "0000,0003,0004" "0004"
printf '%s\n' \
  'Boot0000* Windows Boot Manager	HD(1,GPT,aaaa)/File(\EFI\Microsoft\Boot\bootmgfw.efi)' \
  'Boot0003* Fedora	HD(1,GPT,dead)/File(\EFI\fedora\shimx64.efi)' \
  'Boot0004* Fedora	HD(1,GPT,beef)/File(\EFI\fedora\shimx64.efi)' >"$FAKE_ENTRIES"
bash $B claim-linux;  check "stale Linux entry ignored: BootCurrent wins" "$(cat "$STATE")" "0004,0000,0003"

# Booted from somewhere else (e.g. USB): prefer ACTIVE Linux entry over inactive one
reset "0000,0003,0004" "0009"
printf '%s\n' \
  'Boot0000* Windows Boot Manager	HD(1,GPT,aaaa)/File(\EFI\Microsoft\Boot\bootmgfw.efi)' \
  'Boot0003  Fedora	HD(1,GPT,dead)/File(\EFI\fedora\shimx64.efi)' \
  'Boot0004* Fedora	HD(1,GPT,beef)/File(\EFI\fedora\shimx64.efi)' >"$FAKE_ENTRIES"
bash $B claim-linux;  check "inactive leftover entry loses to active one" "$(cat "$STATE")" "0004,0000,0003"

# Inactive duplicate Windows entry listed first
reset "0002,0005,0000" "0002"
printf '%s\n' \
  'Boot0005  Windows Boot Manager	HD(1,GPT,old0)/File(\EFI\Microsoft\Boot\bootmgfw.efi)' \
  'Boot0000* Windows Boot Manager	HD(1,GPT,aaaa)/File(\EFI\Microsoft\Boot\bootmgfw.efi)' \
  'Boot0002* Fedora	HD(1,GPT,bbbb)/File(\EFI\fedora\shimx64.efi)' >"$FAKE_ENTRIES"
bash $B to-windows;   check "active Windows entry beats stale duplicate" "$(cat "$STATE")" "0000,0002,0005"

# Missing BootOrder: rebuild from all entries, never drop any
reset; : >"$STATE"
bash $B claim-linux;  check "empty BootOrder rebuilt with every entry"   "$(cat "$STATE")" "0002,0000,0001"

# Windows entry never mistaken for Linux even if its text matches
# (booted from elsewhere, so BootCurrent can't decide)
reset "0000,0001,0002" "0009"; sed -i 's/Windows Boot Manager/Windows Boot Manager (shimx64 test)/' "$FAKE_ENTRIES"
bash $B claim-linux;  check "Linux match excludes Windows entry"         "$(cat "$STATE")" "0002,0000,0001"

# No Windows installed -> clear error, nothing written
reset; sed -i '/Windows/d' "$FAKE_ENTRIES"
if bash $B to-windows 2>/dev/null; then r=ran; else r=refused; fi
check "no Windows entry: refuses, no write" "$r/$(writes)" "refused/0"

# Undo last update (rpm-ostree rollback via the same no-password helper)
cat >"$T/rpm-ostree" <<'EOF2'
#!/usr/bin/bash
if [[ $1 == status ]]; then python3 -c "import json,os;print(json.dumps({'deployments':[{} for _ in range(int(os.environ['NDEP']))]}))"
else echo "rpm-ostree $*" >>"$LOG"; fi
EOF2
chmod +x "$T/rpm-ostree"; export RPMOSTREE=$T/rpm-ostree
reset; NDEP=2 bash $B rollback; check "rollback with a previous version: rolls back" "$(grep -c 'rpm-ostree rollback' "$LOG")" "1"
reset; if NDEP=1 bash $B rollback 2>/dev/null; then r=ran; else r=refused; fi
check "rollback with only one version: refuses clearly" "$r/$(grep -c 'rpm-ostree rollback' "$LOG" || true)" "refused/0"

echo; echo "$pass passed, $fail failed"; [[ $fail -eq 0 ]]
