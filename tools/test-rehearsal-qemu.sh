#!/usr/bin/bash
# CI: boot kenai-rehearsal.img in QEMU with Secure Boot ON and real Microsoft +
# Universal Blue (+ Kenai) keys in the firmware db, then read the verdict off the
# serial console.
#   usage: tools/test-rehearsal-qemu.sh kenai-rehearsal.img pass     -> must print PASS
#          tools/test-rehearsal-qemu.sh kenai-rehearsal.img control  -> Kenai key NOT in db: must FAIL
# The control run proves the test can fail (so a PASS means something).
# Needs: qemu-system-x86, ovmf, pip virt-firmware, openssl.
set -euo pipefail
IMG=$1; MODE=$2
CODE=/usr/share/OVMF/OVMF_CODE_4M.secboot.fd
BASE=/usr/share/OVMF/OVMF_VARS_4M.fd
W=$(mktemp -d)
openssl x509 -inform DER -in ublue-sb.der -out "$W/ublue.pem"

args=(--input "$BASE" --output "$W/vars.fd" --enroll-redhat --secure-boot
      --add-db 6b656e61-6900-4000-8000-000000000001 "$W/ublue.pem")
[[ $MODE == pass ]] && args+=(--add-db 6b656e61-6900-4000-8000-000000000002 keys/kenai_db.crt)
virt-fw-vars "${args[@]}"

accel=tcg; [[ -w /dev/kvm ]] && accel=kvm
cp "$IMG" "$W/disk.img"
timeout 900 qemu-system-x86_64 \
  -machine q35,smm=on,accel=$accel -cpu max -m 2048 -nographic -no-reboot \
  -global driver=cfi.pflash01,property=secure,value=on \
  -drive if=pflash,format=raw,unit=0,readonly=on,file="$CODE" \
  -drive if=pflash,format=raw,unit=1,file="$W/vars.fd" \
  -drive if=virtio,format=raw,file="$W/disk.img" \
  </dev/null 2>&1 | tee "rehearsal-$MODE.log" || true

[[ $MODE == control ]] && { ! grep -q "KENAI-REHEARSAL: PASS" "rehearsal-$MODE.log" && grep -qE "KENAI-REHEARSAL: FAIL|Verification failed" "rehearsal-$MODE.log" && { echo "rehearsal control: blocked without the Kenai key, as expected"; exit 0; } || { echo "control did not fail: test is invalid"; exit 1; }; }
want=PASS; [[ $MODE == control ]] && want=FAIL
grep -q "secureboot=1" "rehearsal-$MODE.log" || { echo "Secure Boot was not on in the VM: test invalid"; exit 1; }
grep -q "KENAI-REHEARSAL: $want" "rehearsal-$MODE.log" || { echo "expected $want"; exit 1; }
echo "rehearsal $MODE: got $want as expected"
