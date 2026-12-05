#!/usr/bin/bash
# Run ONCE (Git Bash on Windows works). Makes your Kenai Secure Boot db key.
#   keys/kenai_db.crt  -> commit (CI uses it)
#   keys/kenai_db.der  -> copy to a FAT32 USB for the ASUS BIOS
#   kenai_db.key       -> paste into GitHub secret KENAI_DB_KEY, then DELETE it
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p keys
# MSYS_NO_PATHCONV stops Git Bash turning /CN=... into a Windows path
MSYS_NO_PATHCONV=1 openssl req -new -x509 -newkey rsa:2048 -nodes -sha256 -days 3650 \
  -subj "/CN=Kenai OS Secure Boot DB/" \
  -keyout kenai_db.key -out keys/kenai_db.crt
openssl x509 -in keys/kenai_db.crt -outform DER -out keys/kenai_db.der
echo
echo "Done. Next:"
echo "  1. GitHub repo > Settings > Secrets > Actions > New: KENAI_DB_KEY = contents of kenai_db.key"
echo "  2. Delete kenai_db.key (never commit it)"
echo "  3. Commit keys/kenai_db.crt and keys/kenai_db.der"
