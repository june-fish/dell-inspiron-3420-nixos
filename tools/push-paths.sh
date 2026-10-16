#!/usr/bin/env bash
# push-paths.sh PATH... : copy store paths (with their closures) to the Dell
# so that a slow or flaky link cannot stall the copy. `nix copy` streams one
# NAR per path and cannot resume, so over a weak Wi-Fi link every drop starts
# the transfer again. Here the missing paths go as one zstd archive with
# `rsync --partial` (retried, resumable), and the import runs on the laptop as
# a detached unit so a dropped SSH session cannot leave it half done.
# IP=... overrides the tailnet lookup.
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
IP=${IP:-$("$HERE/dell-ip.sh")}
[ -n "$IP" ] || { echo "Dell not found on the tailnet"; exit 1; }
O=(-o ControlPath=none -o ControlMaster=no -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o LogLevel=ERROR -o ServerAliveInterval=15 -o BatchMode=yes)
r() { ssh "${O[@]}" "root@$IP" "$@"; }
[ $# -gt 0 ] || exit 0

mapfile -t missing < <(nix-store -qR "$@" | r 'while read -r p; do nix-store --check-validity "$p" 2>/dev/null || echo "$p"; done')
[ ${#missing[@]} -gt 0 ] || { echo "push-paths: nothing missing"; exit 0; }
echo "push-paths: ${#missing[@]} path(s) missing on the Dell"

tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
name=push-$(date +%s).nar.zst
nix-store --export "${missing[@]}" | zstd -T0 -6 -q -o "$tmp/$name"
echo "push-paths: archive $(du -h "$tmp/$name" | cut -f1)"

for a in $(seq 1 20); do
	rsync --partial --timeout=60 -e "ssh ${O[*]}" "$tmp/$name" "root@$IP:/var/tmp/" && break
	[ "$a" = 20 ] && { echo "push-paths: rsync kept failing"; exit 1; }
	echo "push-paths: rsync attempt $a failed, retrying"; sleep 10
done

# Old `nix-daemon --stdio` workers from dropped sessions hold path locks.
r 'ps -eo pid,etimes,cmd | awk "\$3==\"nix-daemon\" && \$4==\"--stdio\" && \$2>600 {print \$1}" | xargs -r kill 2>/dev/null; true'
r "zstd=\$(ls -d /nix/store/*-zstd-*-bin/bin/zstd 2>/dev/null | head -1)
   [ -n \"\$zstd\" ] || zstd=\$(command -v zstd)
   systemd-run --unit=dell-push-\$RANDOM --property=Type=oneshot --no-block /run/current-system/sw/bin/bash -c \
     \"\$zstd -dc /var/tmp/$name | /run/current-system/sw/bin/nix-store --import >/dev/null && rm -f /var/tmp/$name\""

last=${missing[${#missing[@]}-1]}
for i in $(seq 1 120); do
	r "nix-store --check-validity ${missing[*]}" >/dev/null 2>&1 && { echo "push-paths: imported"; exit 0; }
	sleep 5
done
echo "push-paths: import did not finish (last path $last)"; exit 1
