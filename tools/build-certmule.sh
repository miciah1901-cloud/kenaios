#!/usr/bin/bash
# Runs in CI (Fedora container). Builds shim_certificate.efi holding Universal
# Blue's certs, signed with your Kenai db key (secret KENAI_DB_KEY).
# Inputs in repo root: ublue-sb.der (Universal Blue signing cert), keys/kenai_db.crt
# (rhboot/certmule now builds certwrapper.efi; the Makefile needs gawk)
set -euo pipefail
dnf -y -q install git make gcc gawk binutils efitools sbsigntools openssl util-linux
[[ -n ${KENAI_DB_KEY:-} ]] || { echo "secret KENAI_DB_KEY missing" >&2; exit 1; }

W=$(mktemp -d)
git clone --depth 1 https://github.com/rhboot/certmule.git "$W/certmule"
: >"$W/certmule/db.esl"
for d in ublue-sb.der; do
  [[ -s $d ]] || continue
  openssl x509 -inform DER -in "$d" -out "$W/${d%.der}.pem"
  cert-to-efi-sig-list -g "$(uuidgen)" "$W/${d%.der}.pem" "$W/${d%.der}.esl"
  cat "$W/${d%.der}.esl" >>"$W/certmule/db.esl"
done
[[ -s $W/certmule/db.esl ]] || { echo "no Universal Blue certs found" >&2; exit 1; }

# binutils >= 2.44 rejects "--target efi-app-*" (it forces the INPUT format too, so the ELF .so
# reads as "file format not recognized"). "-O" sets only the output format; works on old and new.
sed -i 's/--target efi-app-/-O efi-app-/' "$W/certmule/Makefile"
make -C "$W/certmule" update all

umask 077
printf '%s\n' "$KENAI_DB_KEY" >"$W/kenai_db.key"
mkdir -p files/system/usr/lib/kenai
sbsign --key "$W/kenai_db.key" --cert keys/kenai_db.crt \
  --output files/system/usr/lib/kenai/shim_certificate.efi "$W/certmule/certwrapper.efi"
sbverify --cert keys/kenai_db.crt files/system/usr/lib/kenai/shim_certificate.efi
rm -f "$W/kenai_db.key"
# Fingerprint the image checks against MokListRT to confirm the key is trusted
openssl x509 -inform DER -in ublue-sb.der -noout -fingerprint -sha1 | cut -d= -f2 \
  > files/system/usr/lib/kenai/ublue-cert.sha1
