#!/usr/bin/bash
# install-local.sh — try Kenai's boot switching on STOCK Bazzite without
# building the image. Installs into /usr/local + /etc (both writable on Atomic).
# Run from the repo root:  sudo ./install-local.sh
set -euo pipefail
[[ $EUID -eq 0 ]] || { echo "run with sudo" >&2; exit 1; }
S=files/system

install -Dm755 $S/usr/libexec/kenai/kenai-bootctl /usr/local/libexec/kenai/kenai-bootctl
install -Dm755 $S/usr/bin/kenai-switch            /usr/local/bin/kenai-switch
# confirm screen + tile art (paths rewritten from /usr/share to /usr/local/share)
mkdir -p /usr/local/share/kenai/art
cp $S/usr/share/kenai/art/* /usr/local/share/kenai/art/
for f in kenai-confirm kenai-steam-art kenai-ai kenai-health kenai-notice; do
  sed 's#/usr/share/kenai#/usr/local/share/kenai#g; s#/usr/libexec/kenai#/usr/local/libexec/kenai#g' $S/usr/libexec/kenai/$f > /usr/local/libexec/kenai/$f
  chmod 755 /usr/local/libexec/kenai/$f
done
for q in confirm.qml assistant.qml; do
  sed 's#/usr/share/kenai#/usr/local/share/kenai#g' $S/usr/share/kenai/$q > /usr/local/share/kenai/$q
done
sed -e 's#/usr/libexec/kenai#/usr/local/libexec/kenai#' -e 's#/usr/share/kenai#/usr/local/share/kenai#' \
  $S/usr/share/applications/kenai-assistant.desktop > /usr/local/share/applications/kenai-assistant.desktop
python3 -c "import PySide6, evdev" 2>/dev/null || echo "NOTE: python3-pyside6/python3-evdev not on stock Bazzite; confirm screen falls back to a KDE dialog"
install -Dm644 $S/etc/kenai/boot.conf             /etc/kenai/boot.conf
install -Dm644 $S/usr/lib/environment.d/60-kenai-fps.conf /etc/environment.d/60-kenai-fps.conf   # 60 fps cap, all games
install -Dm644 $S/etc/polkit-1/rules.d/49-kenai-bootctl.rules /etc/polkit-1/rules.d/49-kenai-bootctl.rules

mkdir -p /usr/local/share/applications /etc/systemd/user
sed -e 's#/usr/bin/kenai-switch#/usr/local/bin/kenai-switch#' -e 's#/usr/share/kenai#/usr/local/share/kenai#' \
  $S/usr/share/applications/kenai-boot-windows.desktop \
  > /usr/local/share/applications/kenai-boot-windows.desktop
sed 's#/usr/bin/kenai-#/usr/local/bin/kenai-#g' \
  $S/usr/lib/systemd/user/kenai-steam-tile.service > /etc/systemd/user/kenai-steam-tile.service
systemctl --global enable kenai-steam-tile.service
for u in kenai-notice.service; do
  sed 's#/usr/libexec/kenai#/usr/local/libexec/kenai#g' $S/usr/lib/systemd/user/$u > /etc/systemd/user/$u
done
systemctl --global enable kenai-notice.service
for u in kenai-health.service kenai-health.timer; do
  sed 's#/usr/libexec/kenai#/usr/local/libexec/kenai#g' $S/usr/lib/systemd/system/$u > /etc/systemd/system/$u
done
sed -e 's#/usr/bin/kenai-switch#/usr/local/bin/kenai-switch#' -e 's#/usr/share/kenai#/usr/local/share/kenai#' \
  $S/usr/share/applications/kenai-undo-update.desktop > /usr/local/share/applications/kenai-undo-update.desktop
sed 's#/usr/libexec/kenai#/usr/local/libexec/kenai#' \
  $S/usr/lib/systemd/system/kenai-claim-boot.service > /etc/systemd/system/kenai-claim-boot.service

systemctl daemon-reload
systemctl enable --now kenai-claim-boot.service
systemctl enable kenai-health.timer
/usr/local/libexec/kenai/kenai-bootctl status
echo "Installed. Open Desktop Mode once so the 'Boot to Windows' tile gets added to Steam."
