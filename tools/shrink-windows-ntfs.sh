#!/usr/bin/env bash
# Shrink the Windows NTFS filesystem on the Dell (nvme0n1p7) to 52 GiB (size set in
# windows-shrink/shrink-on-laptop.sh, P7_SIZE_NEW), then
# shrink the partition to match. Run from the desktop:
#
#   tools/shrink-windows-ntfs.sh check    read-only checks and dry runs
#   tools/shrink-windows-ntfs.sh commit   checks again, asks, then writes
#
# The laptop side is tools/windows-shrink/shrink-on-laptop.sh; see
# BOOT-RESULTS.md ("Windows shrink") for why a patched ntfsresize is needed.
# The write stage runs under systemd-run on the laptop, so a dropped SSH
# connection does not kill it. A reboot or power loss DURING the NTFS resize
# can destroy the filesystem: make sure nothing else reboots the laptop.
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
STAGE=${1:-check}
IP=${IP:-$("$HERE/dell-ip.sh")}
[ -n "$IP" ] || { echo "Dell not found on the tailnet"; exit 1; }
O=(-o ControlPath=none -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o LogLevel=ERROR -o ServerAliveInterval=15)
r() { ssh "${O[@]}" "root@$IP" "$@"; }
echo "Dell at $IP"

# Patched ntfs-3g, cross-built here (seconds) and copied over; the laptop
# would otherwise have to fetch a whole toolchain and compile it.
echo "building patched ntfs-3g for aarch64"
out=$(nix build --no-link --print-out-paths -f "$HERE/windows-shrink/ntfs3g-patched.nix" out)
NIX_SSHOPTS="${O[*]}" nix copy --no-check-sigs --to "ssh-ng://root@$IP" "$out"
NR=$out/bin/ntfsresize
r "test -x $NR" || { echo "copy to the laptop failed"; exit 1; }

r 'mkdir -p /root/shrink'
scp -q "${O[@]}" "$HERE/windows-shrink/shrink-on-laptop.sh" \
	"$HERE/windows-shrink/ntfs-3g-skip-unused-zero-mft-records.patch" \
	"$HERE/windows-shrink/partition-table-current.sfdisk" "root@$IP:/root/shrink/"

case "$STAGE" in
check)
	r "NTFSRESIZE=$NR bash /root/shrink/shrink-on-laptop.sh check"
	;;
commit)
	r "NTFSRESIZE=$NR bash /root/shrink/shrink-on-laptop.sh check"
	echo
	echo "The check passed. The next step WRITES to the NVMe: it shrinks the"
	echo "NTFS filesystem (moves data and part of \$MFT), then the"
	echo "partition. Stop every other agent/session that might reboot the laptop."
	# CONFIRM=SHRINK skips the prompt (for unattended runs; ssh above would
	# swallow a piped answer).
	if [ "${CONFIRM:-}" = SHRINK ]; then answer=SHRINK; else read -r -p "Type SHRINK to go ahead: " answer </dev/tty; fi
	[ "$answer" = SHRINK ] || { echo "not confirmed, nothing written"; exit 1; }
	unit=shrink-windows-$(date +%s)
	r "rm -f /root/shrink/commit.log; touch /run/NO-REBOOT-ntfsresize-running
	   systemd-run --unit=$unit --collect --setenv=PATH=/run/current-system/sw/bin:/run/wrappers/bin -p StandardOutput=append:/root/shrink/commit.log \
	     -p StandardError=append:/root/shrink/commit.log \
	     /run/current-system/sw/bin/bash -c 'NTFSRESIZE=$NR bash /root/shrink/shrink-on-laptop.sh commit; echo EXIT=\$?; rm -f /run/NO-REBOOT-ntfsresize-running'"
	echo "started $unit on the laptop; following /root/shrink/commit.log"
	echo "(if this connection drops the job keeps running; re-attach with:"
	echo "  ssh root@$IP tail -F /root/shrink/commit.log)"
	r "until grep -q '^EXIT=' /root/shrink/commit.log 2>/dev/null; do sleep 2; done &
	   waiter=\$!
	   tail -n +1 -F /root/shrink/commit.log --pid=\$waiter 2>/dev/null | tr '\r' '\n' | grep --line-buffered -v 'percent completed'
	   grep '^EXIT=' /root/shrink/commit.log"
	;;
*)
	echo "usage: $0 check|commit" >&2; exit 2 ;;
esac
