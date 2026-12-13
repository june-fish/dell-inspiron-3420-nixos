#!/usr/bin/env bash
# Install a NixOS configuration onto the Dell's NVMe, next to Windows. Which
# one: nixosConfigurations.$DELLIMG_CONFIG (default: example, hosts/example)
# of this repository's flake, or of your own flake when DELLIMG_FLAKE names
# one (a flake with this repository as its input `dellimg`; this checkout is
# then used for that input, so uncommitted work here is what gets built).
# DELLIMG_TAILSCALE_SECRET: a sops file with `tailscale_authkey`, installed
# as the system's Tailscale auth key by the install stage. Run from the
# desktop, with the laptop booted from the live stick (any entry; the NVMe
# must be unused). Stages, each re-checking its preconditions:
#
#   tools/install-ssd.sh format    FAT on p9 (DELLBOOT), btrfs on p10 with
#                                  subvolumes @ @home @var @nix; refuses
#                                  unless p9/p10 sit exactly where expected
#                                  (p10 may hold nothing, or the old ZFS
#                                  label: wipe it with WIPE_P10=1)
#   tools/install-ssd.sh mount     mount everything at /mnt (after a reboot)
#   tools/install-ssd.sh build     build the system into /mnt's Nix store
#   tools/install-ssd.sh install   nixos-install, Tailscale key, firmware copy
#   tools/install-ssd.sh efi       boot entry "NixOS (SSD)" after USB
#   tools/install-ssd.sh umount    unmount /mnt (before a reboot)
#   tools/install-ssd.sh deploy    with the SSD system running: build the
#                                  current config into its store, make it
#                                  the boot default (reboot to use it:
#                                  tools/boot-ssd-once.sh, then
#                                  tools/dell-reboot.sh ssd)
#   tools/install-ssd.sh x86       with the SSD system running: build only
#                                  the x86-built parts (kernel, device
#                                  trees) here and copy them into its
#                                  store, so that `nixos-rebuild switch
#                                  --flake` works on the laptop
#                                  itself (it cannot build x86 derivations;
#                                  its checkout must be at the same commit,
#                                  linux submodule and flake.lock included)
#
# Disk layout (512-byte sectors; p1-p8 are firmware/Windows, never touched):
#   p7  Windows  804864    + 109051904 (52 GiB, after the shrink)
#   p9  DELLBOOT 109856768 + 2097152   (1 GiB, ESP type)
#   p10 nixos    111953920 + 385832960 (184 GiB, up to p8 WINRETOOLS)
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
REPO=$(dirname "$HERE")
STAGE=${1:-}
IP=${IP:-$("$HERE/dell-ip.sh")}
[ -n "$IP" ] || { echo "Dell not found on the tailnet"; exit 1; }
O=(-o ControlPath=none -o ControlMaster=no -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o LogLevel=ERROR -o ServerAliveInterval=15 -o BatchMode=yes)
r() { ssh "${O[@]}" "root@$IP" "$@"; }
STORE="ssh-ng://root@$IP?remote-store=local?root=/mnt"
export NIX_SSHOPTS="${O[*]}"
CONFIG=${DELLIMG_CONFIG:-example}
if [ -n "${DELLIMG_FLAKE:-}" ]; then
	FLAKE=$DELLIMG_FLAKE
	FLAKE_ARGS=(--override-input dellimg "path:$REPO" --no-write-lock-file)
else
	FLAKE="path:$REPO"
	FLAKE_ARGS=()
fi
DISK=/dev/nvme0n1
P9_START=109856768; P9_SIZE=2097152
P10_START=111953920; P10_SIZE=385832960
LINUX_T=0FC63DAF-8483-4772-8E79-3D69D8477DE4
OPTS=compress=zstd,noatime
echo "Dell at $IP, stage $STAGE"

case "$STAGE" in
format)
	r "set -e
	   [ \"\$(cat /sys/class/block/nvme0n1p9/start)\" = $P9_START ] && [ \"\$(cat /sys/class/block/nvme0n1p9/size)\" = $P9_SIZE ] || { echo 'p9 not where expected'; exit 1; }
	   [ \"\$(cat /sys/class/block/nvme0n1p10/start)\" = $P10_START ] && [ \"\$(cat /sys/class/block/nvme0n1p10/size)\" = $P10_SIZE ] || { echo 'p10 not where expected'; exit 1; }
	   grep -q nvme0n1 /proc/mounts && { echo 'something on the NVMe is mounted'; exit 1; } || true
	   t=\$(blkid -p -o value -s TYPE /dev/nvme0n1p10 || true)
	   if [ -n \"\$t\" ]; then
	     if [ \"\$t\" = zfs_member ] && [ '${WIPE_P10:-}' = 1 ]; then
	       wipefs -a /dev/nvme0n1p10
	     else
	       echo \"p10 holds a \$t filesystem; not touching it (WIPE_P10=1 wipes a ZFS label)\"; exit 1
	     fi
	   fi
	   sfdisk --part-type $DISK 10 $LINUX_T
	   sfdisk --part-label $DISK 10 dell-nixos
	   partx -u $DISK || true; udevadm settle
	   mkfs.vfat -F 32 -n DELLBOOT /dev/nvme0n1p9
	   mkfs.btrfs -f -L dell-nixos /dev/nvme0n1p10
	   udevadm settle
	   mkdir -p /mnt; mount -t btrfs /dev/nvme0n1p10 /mnt
	   for s in @ @home @var @nix; do btrfs subvolume create /mnt/\$s; done
	   btrfs subvolume list /mnt
	   umount /mnt
	   sfdisk --dump $DISK"
	"$0" mount
	;;
mount)
	r "set -e
	   dev=/dev/disk/by-label/dell-nixos
	   mountpoint -q /mnt || mount -o subvol=@,$OPTS \$dev /mnt
	   for s in home var nix; do mkdir -p /mnt/\$s; mountpoint -q /mnt/\$s || mount -o subvol=@\$s,$OPTS \$dev /mnt/\$s; done
	   mkdir -p /mnt/boot /mnt/tmp; chmod 1777 /mnt/tmp
	   mountpoint -q /mnt/boot || mount -o umask=0077 /dev/disk/by-label/DELLBOOT /mnt/boot
	   df -h /mnt /mnt/nix /mnt/var /mnt/home /mnt/boot"
	;;
build|deploy|x86)
	if [ "$STAGE" != build ]; then
		r "grep -q dell.dt=ssd /proc/cmdline" || { echo "not the SSD system"; exit 1; }
		STORE="ssh-ng://root@$IP"
	fi
	# x86-built parts (kernel, its modules, device trees) are built here and
	# copied; the rest builds or substitutes on the laptop, straight into
	# /mnt's store. Which ones: every x86_64 derivation that an aarch64 one
	# takes as input.
	DRV=$(nix eval --raw "${FLAKE_ARGS[@]}" "$FLAKE#nixosConfigurations.$CONFIG.config.system.build.toplevel.drvPath")
	x86=$(nix derivation show -r "$DRV" | python3 -I -c '
import json, sys
d = json.load(sys.stdin)
d = d.get("derivations", d)
def key(i): return i if i.startswith("/nix/store/") else "/nix/store/" + i
d = {key(k): v for k, v in d.items()}
need = set()
for k, v in d.items():
    if v["system"] == "x86_64-linux": continue
    drvs = v.get("inputs", {}).get("drvs") or v.get("inputDrvs", {})
    for i, o in drvs.items():
        i = key(i)
        if d.get(i, {}).get("system") == "x86_64-linux":
            outs = o["outputs"] if isinstance(o, dict) else o
            need.add(i + "^" + ",".join(outs))
print("\n".join(sorted(need)))')
	echo "x86-built inputs:"; echo "$x86"
	x86_drvs=()
	if [ -n "$x86" ]; then mapfile -t x86_drvs <<<"$x86"; fi
	# A slow extra binary cache must not stop a build: cache.nixos.org only.
	# At most 15 build threads per build on the desktop, two builds at once:
	# one derivation at a time, 15 cores for it.
	outs=$(nix build --no-link --print-out-paths --option substituters https://cache.nixos.org/ --fallback \
		--option max-jobs 1 --option cores 15 "${x86_drvs[@]}")
	out_paths=()
	if [ -n "$outs" ]; then mapfile -t out_paths <<<"$outs"; fi
	if [ "$STAGE" = deploy ]; then
		# Large sources the remote build would also copy (the kernel source
		# alone is 686 MB): send them and the x86 outputs resumably first.
		big=$(nix derivation show -r "$DRV" | python3 -I -c '
import json, subprocess, sys
d = json.load(sys.stdin)
d = d.get("derivations", d)
srcs = set()
for v in d.values():
    for s in v.get("inputs", {}).get("srcs") or v.get("inputSrcs", []):
        srcs.add(s if s.startswith("/nix/store/") else "/nix/store/" + s)
for s in sorted(srcs):
    out = subprocess.run(["nix", "path-info", "-s", s], capture_output=True, text=True).stdout.split()
    if len(out) == 2 and int(out[1]) > 50_000_000:
        print(s)')
		big_paths=()
		if [ -n "$big" ]; then mapfile -t big_paths <<<"$big"; fi
		IP=$IP "$HERE/push-paths.sh" "${out_paths[@]}" "${big_paths[@]}"
	fi
	nix copy --no-check-sigs --to "$STORE" "${out_paths[@]}"
	if [ "$STAGE" = x86 ]; then
		echo "x86 parts are in the Dell's store; nixos-rebuild switch on the laptop can use them"
		exit 0
	fi
	TOP=$(nix build --no-link --print-out-paths --eval-store auto --store "$STORE" \
		--option substituters https://cache.nixos.org/ --fallback "${FLAKE_ARGS[@]}" \
		"$FLAKE#nixosConfigurations.$CONFIG.config.system.build.toplevel")
	echo "$TOP" | tee "$REPO/.ssd-toplevel"
	if [ "$STAGE" = deploy ]; then
		r "set -e; nix-env -p /nix/var/nix/profiles/system --set $TOP
		   $TOP/bin/switch-to-configuration boot
		   cat /boot/EFI/dell-linux/grub.cfg | grep -E 'menuentry|default'"
	fi
	;;
install)
	TOP=$(cat "$REPO/.ssd-toplevel")
	r "set -e; mountpoint -q /mnt/boot && mountpoint -q /mnt/nix || { echo 'run the mount stage'; exit 1; }
	   test -e /mnt$TOP/init
	   nixos-install --root /mnt --system $TOP --no-root-passwd --no-channel-copy
	   ls -la /mnt/boot/EFI/dell-linux; cat /mnt/boot/EFI/dell-linux/grub.cfg"
	# Tailscale auth key: decrypted here, piped straight to a root-only file
	# on the SSD (never in the repo, the Nix store or the desktop's disk).
	if [ -n "${DELLIMG_TAILSCALE_SECRET:-}" ]; then
	SOPS_AGE_KEY_FILE=${SOPS_AGE_KEY_FILE:-$HOME/.config/sops/age/keys.txt} \
	nix shell nixpkgs#sops -c sops -d --extract '["tailscale_authkey"]' "$DELLIMG_TAILSCALE_SECRET" |
		r "umask 077; install -d -m 700 /mnt/var/lib/dell-tailscale; cat > /mnt/var/lib/dell-tailscale/authkey; test -s /mnt/var/lib/dell-tailscale/authkey && echo 'tailscale key in place'"
	fi
	# GPU zap shader + ADSP image, for when Windows cannot be mounted.
	r "set -e; d=/mnt/var/lib/dell-firmware; install -d -m 700 \$d
	   mkdir -p /run/wfw; mount -t ntfs3 -o ro /dev/disk/by-label/OS /run/wfw
	   repo=/run/wfw/Windows/System32/DriverStore/FileRepository
	   cp \$(find \$repo -maxdepth 2 -ipath '*qcdx8180*' -name qcdxkmsuc8180.mbn | head -n1) \$d/
	   cp \$(find \$repo -maxdepth 2 -ipath '*qcsubsys_ext_adsp8180*' -name qcadsp8180.mbn | head -n1) \$d/
	   umount /run/wfw; chmod 600 \$d/*; ls -la \$d"
	;;
efi)
	r "set -e
	   efibootmgr | grep -q 'NixOS (SSD)' || efibootmgr -q -c -d $DISK -p 9 -L 'NixOS (SSD)' -l '\\EFI\\dell-linux\\grubaa64.efi'
	   n=\$(efibootmgr | sed -n 's/^Boot\\([0-9A-F]*\\)\\* NixOS (SSD).*/\\1/p' | head -n1)
	   efibootmgr -q -o 0000,\$n,0003
	   efibootmgr"
	;;
umount)
	r "set -e; sync; umount -R /mnt && echo unmounted"
	;;
*)
	sed -n '2,/^set -euo/p' "$0" | sed '$d'; exit 2 ;;
esac
