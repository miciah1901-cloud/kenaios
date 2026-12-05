#!/usr/bin/bash
# Builds kenai-rehearsal.img: a USB image that tests the arrow-key-free NVIDIA key
# chain on real hardware WITHOUT installing anything.
#   firmware -> Fedora shim (Microsoft-signed) -> shim_certificate.efi (Kenai key)
#   -> Fedora grub -> Bazzite kernel -> tools/rehearsal/init  => PASS / FAIL on screen
# All boot files are taken from the built Kenai image, so it tests what ships.
# Runs in CI (Ubuntu): needs podman, busybox-static, cpio, mtools, fdisk, openssl, xz-utils, zstd.
#   usage: tools/build-rehearsal.sh ghcr.io/<owner>/kenai-os:latest [out.img]
set -euo pipefail
IMG=$1; OUT=${2:-kenai-rehearsal.img}
die() { echo "build-rehearsal: $*" >&2; exit 1; }
[[ -s ublue-sb.der ]] || die "ublue-sb.der missing (fetch step)"
W=$(mktemp -d)

# --- boot files from the shipped image
ctr=$(podman create "$IMG" /bin/true)
trap 'podman rm -f "$ctr" >/dev/null 2>&1 || true' EXIT
inimg() { podman run --rm --entrypoint /bin/sh "$IMG" -c "$1"; }
kver=$(inimg 'ls /usr/lib/modules | sort -V | tail -n1')
podman cp "$ctr:/usr/lib/modules/$kver/vmlinuz" "$W/vmlinuz"
podman cp "$ctr:/usr/lib/kenai/shim_certificate.efi" "$W/shim_certificate.efi"
for f in shimx64.efi grubx64.efi mmx64.efi; do
  p=$(inimg "find /usr/lib/bootupd/updates /boot/efi /usr/lib/efi -path '*EFI/fedora/$f' 2>/dev/null | head -n1")
  if [[ -n $p ]]; then podman cp "$ctr:$p" "$W/$f"
  elif [[ $f != mmx64.efi ]]; then die "$f not found in image"; fi
done

# The real NVIDIA module (signed by Universal Blue) for the signature test
nv=$(inimg "find /usr/lib/modules/$kver -name 'nvidia.ko*' | head -n1")
[[ -n $nv ]] || die "nvidia.ko not found in image"
podman cp "$ctr:$nv" "$W/$(basename "$nv")"
case $nv in
  *.xz)  xz -d "$W/nvidia.ko.xz" ;;
  *.zst) zstd -q -d --rm "$W/nvidia.ko.zst" ;;
  *.gz)  gzip -d "$W/nvidia.ko.gz" ;;
esac

# --- tiny initramfs: busybox + the rehearsal check + the cert to look for
R=$W/ir; mkdir -p "$R"/{bin,proc,sys,dev,kenai}
cp "$(command -v busybox)" "$R/bin/busybox"; ln -s busybox "$R/bin/sh"
file -L "$R/bin/busybox" | grep -q 'statically linked' || die "busybox must be static (apt install busybox-static)"
install -m755 tools/rehearsal/init "$R/init"
cp ublue-sb.der "$R/kenai/ublue-cert.der"
cp "$W/nvidia.ko" "$R/kenai/nvidia.ko"
openssl x509 -inform DER -in ublue-sb.der -noout -subject -nameopt multiline \
  | sed -n 's/^ *commonName *= //p' >"$R/kenai/ublue-cert.cn"
[[ -s $R/kenai/ublue-cert.cn ]] || die "could not read cert CN"
(cd "$R" && find . | cpio -o -H newc --quiet | gzip -9) >"$W/rehearsal.cpio.gz"

cat >"$W/grub.cfg" <<'EOF'
set timeout=2
set default=0
menuentry "Kenai NVIDIA key rehearsal (installs nothing)" {
  linux /kenai/vmlinuz console=ttyS0,115200 console=tty0 loglevel=4
  initrd /kenai/rehearsal.img
}
EOF

# --- GPT disk with one EFI System Partition (works with Rufus DD / balenaEtcher)
rm -f "$OUT"; truncate -s 320M "$OUT"
printf 'label: gpt\nstart=2048, size=614400, type=C12A7328-F81F-11D2-BA4B-00A0C93EC93B, name="KENAI-TEST"\n' \
  | sfdisk --quiet "$OUT"
P="$OUT@@1M"
mformat -i "$P" -F -T 614400 -v KENAITEST ::
mmd -i "$P" ::/EFI ::/EFI/BOOT ::/EFI/fedora ::/kenai
mcopy -i "$P" "$W/shimx64.efi" ::/EFI/BOOT/BOOTX64.EFI
mcopy -i "$P" "$W/grubx64.efi" ::/EFI/BOOT/grubx64.efi
mcopy -i "$P" "$W/shim_certificate.efi" ::/EFI/BOOT/shim_certificate.efi   # shim loads it from its own folder
[[ -f $W/mmx64.efi ]] && mcopy -i "$P" "$W/mmx64.efi" ::/EFI/BOOT/mmx64.efi
mcopy -i "$P" "$W/grub.cfg" ::/EFI/BOOT/grub.cfg
mcopy -i "$P" "$W/grub.cfg" ::/EFI/fedora/grub.cfg                          # Fedora grub's prefix
mcopy -i "$P" "$W/vmlinuz" ::/kenai/vmlinuz
mcopy -i "$P" "$W/rehearsal.cpio.gz" ::/kenai/rehearsal.img
echo "built $OUT (kernel $kver)"
