#!/usr/bin/bash
# Tests the rehearsal USB's decision logic with fake sysfs/efivars/dmesg.
# (The real boot chain runs in CI under QEMU + Secure Boot: tools/test-rehearsal-qemu.sh)
set -euo pipefail
cd "$(dirname "$0")/.."
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
I=tools/rehearsal/init
printf '\x30\x82\x01\x0aUBLUE-CERT-BYTES-\x01\x02\x03' >"$T/cert.der"
echo "Universal Blue kernel signing" >"$T/cn"
printf '\x07\x00\x00\x00\x01' >"$T/sb_on"; printf '\x07\x00\x00\x00\x00' >"$T/sb_off"
{ printf 'ESLHEADER....'; cat "$T/cert.der"; printf 'OTHERCERT'; } >"$T/mok_with"
printf 'ESLHEADER....OTHERCERTONLY' >"$T/mok_without"
printf '#!/bin/sh\necho "integrity: Loaded X.509 cert '"'"'Universal Blue kernel signing: 2be991'"'"'"\n' >"$T/dmesg_ok"
printf '#!/bin/sh\necho "integrity: Loaded X.509 cert '"'"'Microsoft UEFI CA'"'"'"\n' >"$T/dmesg_no"
printf '#!/bin/sh\necho "insmod: cannot insert '"'"'$1'"'"': No such device"; exit 1\n' >"$T/ins_ok"
printf '#!/bin/sh\nexit 0\n' >"$T/ins_loaded"
printf '#!/bin/sh\necho "insmod: cannot insert '"'"'$1'"'"': Key was rejected by service"; exit 1\n' >"$T/ins_rej"
printf '#!/bin/sh\necho "insmod: cannot insert '"'"'$1'"'"': Required key not available"; exit 1\n' >"$T/ins_nokey"
touch "$T/nvidia.ko"
chmod +x "$T/dmesg_ok" "$T/dmesg_no" "$T/ins_ok" "$T/ins_loaded" "$T/ins_rej" "$T/ins_nokey"
pass=0; fail=0
check() { if [[ $2 == "$3" ]]; then echo "PASS  $1"; pass=$((pass+1)); else echo "FAIL  $1 (got '$2', want '$3')"; fail=$((fail+1)); fi; }
run() { # sb mok insmod [mokefi]
  KENAI_TEST=1 CERT=$T/cert.der CN_FILE=$T/cn SBVAR=$T/$1 MOKVAR=$T/$2 MOKEFI=${4:-/nonexistent} \
    DMESG=$T/dmesg_ok NVKO=$T/nvidia.ko INSMOD=$T/$3 sh $I | sed -n 's/.*KENAI-REHEARSAL: //p'
}
check "all good (VM: no GPU, signature accepted) -> PASS"  "$(run sb_on mok_with ins_ok)" "PASS"
check "all good (real PC: driver loads) -> PASS"           "$(run sb_on mok_with ins_loaded)" "PASS"
check "Secure Boot off -> FAIL"                            "$(run sb_off mok_with ins_ok)" "FAIL"
check "Kenai key not in BIOS db (shim skipped file) -> FAIL" "$(run sb_on mok_without ins_rej)" "FAIL"
check "in MOK list but kernel rejects module -> FAIL"      "$(run sb_on mok_with ins_rej)" "FAIL"
check "'Required key not available' -> FAIL"               "$(run sb_on mok_with ins_nokey)" "FAIL"
check "cert in kernel log (db) doesn't fake a PASS"        "$(KENAI_TEST=1 CERT=$T/cert.der CN_FILE=$T/cn SBVAR=$T/sb_on MOKVAR=$T/mok_with DMESG=$T/dmesg_ok NVKO=$T/nvidia.ko INSMOD=$T/ins_rej sh $I | sed -n 's/.*KENAI-REHEARSAL: //p')" "FAIL"
check "MOK list read via efivars fallback -> PASS"         "$(run sb_on /nonexistent ins_ok "$T/mok_with")" "PASS"
check "missing NVIDIA module can't fake a PASS"            "$(KENAI_TEST=1 CERT=$T/cert.der CN_FILE=$T/cn SBVAR=$T/sb_on MOKVAR=$T/mok_with DMESG=$T/dmesg_ok NVKO=/nonexistent INSMOD=$T/ins_ok sh $I | sed -n 's/.*KENAI-REHEARSAL: //p')" "FAIL"
check "missing cert file can't fake a PASS"                "$(KENAI_TEST=1 CERT=/nonexistent CN_FILE=$T/cn SBVAR=$T/sb_on MOKVAR=$T/mok_with DMESG=$T/dmesg_ok NVKO=$T/nvidia.ko INSMOD=$T/ins_ok sh $I | sed -n 's/.*KENAI-REHEARSAL: //p')" "FAIL"
out=$(KENAI_TEST=1 CERT=$T/cert.der CN_FILE=$T/cn SBVAR=$T/sb_on MOKVAR=$T/mok_without DMESG=$T/dmesg_no NVKO=$T/nvidia.ko INSMOD=$T/ins_rej sh $I)
check "FAIL screen tells you not to install + why"         "$(grep -c 'Do NOT install yet\|kenai_db.der is in the BIOS db' <<<"$out")" "2"
echo; echo "$pass passed, $fail failed"; [[ $fail -eq 0 ]]
