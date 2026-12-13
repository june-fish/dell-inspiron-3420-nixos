#!/usr/bin/env bash
# Runs ON THE LAPTOP as root (copied there by ../shrink-windows-ntfs.sh).
#
#   shrink-on-laptop.sh check    read-only: preconditions, build the patched
#                                ntfsresize, --info and --no-action dry runs
#   shrink-on-laptop.sh commit   everything in "check" again, then shrink the
#                                NTFS filesystem, verify it, then shrink the
#                                partition to match, verify again
#
# Why a patched ntfsresize: Windows left 80 MFT records it never used
# entirely zero (records 16 and 21-23, and the last 76 records of $MFT). All
# are marked free in the $MFT bitmap. Stock ntfs-3g fails the multi-sector
# fixup on them with EINVAL and aborts ("Reading inode 16 failed"); the patch
# skips such a record only if the $MFT bitmap says it is not in use.
#
# Test hooks (used on the desktop against image files, never set them on
# the laptop): DISK, PART, TEST_MODE=1.
set -euo pipefail

STAGE=${1:-}
HERE=$(cd "$(dirname "$0")" && pwd)
DISK=${DISK:-/dev/nvme0n1}
PART=${PART:-/dev/nvme0n1p7}
TEST_MODE=${TEST_MODE:-0}

P7_UUID=BBF80D6D-55C3-4D70-AFD0-D668A4FD5FB7
P7_START=804864
P7_SIZE_OLD=385146880        # sectors, current (= NTFS size + 1)
P7_SIZE_NEW=109051904        # sectors, 52 GiB (ntfsresize minimum 34694 MiB + ~18 GiB free)
NEW_BYTES=$((P7_SIZE_NEW * 512))
NTFS_SECTORS_OLD=385146879
# sha256 of the NTFS boot sector as of 2026-10-15 (same as the backup copy
# in ~/dell3420-windows-backup/2026-10-15-partition-fix/)
BS_SHA=f55f1f4c8d234100b329f74bba29d806df9d5f714bc6b7e3427f40ab7cae6e25
EXPECTED_TABLE=$HERE/partition-table-current.sfdisk
PATCH=$HERE/ntfs-3g-skip-unused-zero-mft-records.patch
LOG=$HERE/logs
mkdir -p "$LOG"

die() { echo; echo "STOP: $*" >&2; exit 1; }
say() { echo; echo "== $*"; }

le64() {  # le64 <file-or-dev> <byte offset>: little-endian signed 64-bit
	od -An -t d8 -j "$2" -N 8 "$1" | tr -d ' '
}

# Partition lines of an sfdisk dump, device names stripped, one per line.
table_body() {
	grep -E '^(label|label-id|first-lba|last-lba|sector-size|unit):|: start=' |
		sed -E 's/^[^ ]+ : /PART : /'
}

check_table() {   # $1 = expected p7 size
	local want=$1 cur p7
	cur=$(sfdisk --dump "$DISK" 2>/dev/null) || die "sfdisk --dump $DISK failed"
	p7=$(grep -i "uuid=$P7_UUID" <<<"$cur") || die "partition with uuid $P7_UUID not found"
	grep -q "start= *$P7_START," <<<"$p7" || die "p7 does not start at $P7_START: $p7"
	grep -q "size= *$want," <<<"$p7" || die "p7 is not $want sectors: $p7"
	# whole table must equal the saved one, except p7's size
	diff <(table_body <"$EXPECTED_TABLE" | sed -E "s/size= *$P7_SIZE_OLD,/size=P7SIZE,/") \
	     <(table_body <<<"$cur" | sed -E "s/size= *$want,/size=P7SIZE,/") >/dev/null ||
		die "partition table differs from $EXPECTED_TABLE in more than p7's size"
	if [ "$TEST_MODE" != 1 ]; then
		[ "$(cat "/sys/class/block/$(basename "$PART")/start")" = "$P7_START" ] || die "kernel view: p7 start differs"
		[ "$(cat "/sys/class/block/$(basename "$PART")/size")" = "$want" ] || die "kernel view: p7 size is not $want"
	fi
	echo "partition table ok (p7 start $P7_START, size $want sectors)"
}

check_unused() {
	local d
	d=$(basename "$DISK")
	if grep -q "$d" /proc/mounts; then die "something on $DISK is mounted:
$(grep "$d" /proc/mounts)"; fi
	if grep -q "$d" /proc/swaps 2>/dev/null; then die "swap on $DISK is active"; fi
	if [ "$TEST_MODE" != 1 ] && [ -d "/sys/class/block/$(basename "$PART")/holders" ] &&
	   [ -n "$(ls "/sys/class/block/$(basename "$PART")/holders")" ]; then
		die "$PART has holders (dm/loop?)"
	fi
	if command -v fuser >/dev/null && fuser -s "$PART" 2>/dev/null; then die "a process has $PART open"; fi
	echo "nothing on $DISK is mounted or in use"
}

check_bootsector_original() {
	local sha
	sha=$(head -c 512 "$PART" | sha256sum | cut -d' ' -f1)
	[ "$sha" = "$BS_SHA" ] || die "NTFS boot sector changed since the analysis (sha $sha); re-check before shrinking"
	[ "$(le64 "$PART" 40)" = "$NTFS_SECTORS_OLD" ] || die "NTFS size is not $NTFS_SECTORS_OLD sectors"
	echo "NTFS boot sector unchanged (OEM NTFS, $NTFS_SECTORS_OLD sectors, MFT at LCN $(le64 "$PART" 48))"
}

build_ntfsresize() {
	if [ -n "${NTFSRESIZE:-}" ]; then echo "using NTFSRESIZE=$NTFSRESIZE"; return; fi
	say "building ntfs-3g with the zero-record patch (a few minutes on first run)"
	local out
	out=$(nix --extra-experimental-features "nix-command flakes" build --impure --no-link --print-out-paths --expr "
	  let pkgs = (builtins.getFlake \"nixpkgs\").legacyPackages.\${builtins.currentSystem};
	      p = pkgs.ntfs3g.overrideAttrs (o: {
	        pname = \"ntfs3g-dell\";
	        patches = (o.patches or []) ++ [ (builtins.path { path = $PATCH; name = \"zero-mft.patch\"; }) ];
	      });
	  in p.bin or p.out") || die "nix build of patched ntfs-3g failed"
	NTFSRESIZE=
	for p in $out; do [ -x "$p/bin/ntfsresize" ] && NTFSRESIZE=$p/bin/ntfsresize; done
	[ -n "$NTFSRESIZE" ] || die "no ntfsresize in $out"
	echo "patched ntfsresize: $NTFSRESIZE"
}

check_patched() {
	grep -q "Skipping unused MFT record" "$NTFSRESIZE" ||
		die "$NTFSRESIZE does not contain the patch"
	{ "$NTFSRESIZE" --version 2>&1 || true; } | sed -n 1p
}

run_logged() {   # run_logged <name> cmd...   (output -> $LOG/<name>.log)
	local name=$1; shift
	echo "\$ $*"
	set +e
	"$@" >"$LOG/$name.log" 2>&1
	local rc=$?
	set -e
	tr '\r' '\n' <"$LOG/$name.log" | grep -v -E 'percent completed|^Failed to read of MFT|^Skipping unused MFT record' | sed 's/^/   /' || true
	local skipped
	skipped=$(grep -c '^Skipping unused MFT record' "$LOG/$name.log" || true)
	[ "$skipped" = 0 ] || echo "   ($skipped skip messages for never-used MFT records, see $LOG/$name.log)"
	return $rc
}

info_and_dry_run() {
	say "ntfsresize --info (read-only)"
	run_logged info "$NTFSRESIZE" --info "$PART" || die "ntfsresize --info failed"
	local min
	min=$(grep -o 'You might resize at [0-9]*' "$LOG/info.log" | grep -o '[0-9]*$') ||
		die "could not read the minimum size from ntfsresize --info"
	[ "$min" -lt $((NEW_BYTES - 4 * 1024 * 1024 * 1024)) ] ||
		die "minimum NTFS size $min bytes is too close to the target $NEW_BYTES"
	echo "minimum size $((min / 1048576)) MiB, target $((NEW_BYTES / 1048576)) MiB: ok"

	say "ntfsresize --no-action --size $NEW_BYTES (read-only test run)"
	run_logged dryrun "$NTFSRESIZE" --no-action --size "$NEW_BYTES" "$PART" ||
		die "ntfsresize dry run failed"
	grep -q "The read-only test run ended successfully" "$LOG/dryrun.log" ||
		die "dry run did not report success"
}

new_table() {
	sed -E "/uuid=$P7_UUID/ s/size= *$P7_SIZE_OLD,/size=   $P7_SIZE_NEW,/" "$EXPECTED_TABLE" |
		grep -v '^device:' >"$HERE/partition-table-new.sfdisk"
	grep -q "size=   $P7_SIZE_NEW, .*uuid=$P7_UUID" "$HERE/partition-table-new.sfdisk" ||
		die "could not build the new partition table"
	[ "$(diff "$EXPECTED_TABLE" "$HERE/partition-table-new.sfdisk" | grep -c '^[<>]')" = 3 ] ||
		die "new partition table differs in more than p7's size"
	sfdisk --no-act "$DISK" <"$HERE/partition-table-new.sfdisk" >"$LOG/sfdisk-dry.log" 2>&1 ||
		{ tail -5 "$LOG/sfdisk-dry.log"; die "sfdisk dry run failed"; }
	echo "new partition table prepared and dry-run ok: $HERE/partition-table-new.sfdisk"
}

preflight() {
	[ "$(id -u)" = 0 ] || [ "$TEST_MODE" = 1 ] || die "run as root"
	say "preconditions"
	check_unused
	check_table "$P7_SIZE_OLD"
	check_bootsector_original
	build_ntfsresize
	check_patched
	info_and_dry_run
	say "partition table dry run"
	new_table
}

case "$STAGE" in
check)
	preflight
	say "CHECK PASSED. Nothing was written."
	;;
commit)
	preflight
	say "SHRINKING THE NTFS FILESYSTEM to $NEW_BYTES bytes (do not reboot or power off now)"
	# ntfsresize asks "Are you sure you want to proceed (y/[n])?"
	run_logged resize sh -c "echo y | '$NTFSRESIZE' --size $NEW_BYTES '$PART'" ||
		die "ntfsresize FAILED. Do NOT touch the partition table. Keep $LOG and ask for help."
	grep -q "Successfully resized NTFS on device" "$LOG/resize.log" ||
		die "ntfsresize did not report success. Do NOT touch the partition table."
	sync

	say "verifying the shrunk filesystem"
	ns=$(le64 "$PART" 40)
	echo "NTFS size now $ns sectors"
	[ "$ns" -le $((P7_SIZE_NEW - 1)) ] && [ "$ns" -ge $((P7_SIZE_NEW - 16)) ] ||
		die "NTFS size $ns does not fit just inside $P7_SIZE_NEW sectors. Partition NOT changed."
	cmp -s <(head -c 512 "$PART") <(dd if="$PART" bs=512 skip=$((P7_SIZE_NEW - 1)) count=1 status=none) ||
		die "backup boot sector missing at the new partition end. Partition NOT changed."
	run_logged after-resize "$NTFSRESIZE" --info --force "$PART" ||
		die "ntfsresize --info fails on the shrunk filesystem. Partition NOT changed."
	grep -q "Current volume size: $(((ns + 1) * 512)) bytes" "$LOG/after-resize.log" ||
		die "unexpected volume size after resize. Partition NOT changed."

	say "shrinking partition 7 to $P7_SIZE_NEW sectors (filesystem already fits)"
	check_unused
	check_table "$P7_SIZE_OLD"
	sfdisk --no-act "$DISK" <"$HERE/partition-table-new.sfdisk" >/dev/null 2>&1 || die "sfdisk dry run failed"
	sfdisk "$DISK" <"$HERE/partition-table-new.sfdisk" >"$LOG/sfdisk.log" 2>&1 ||
		{ tail -5 "$LOG/sfdisk.log"; die "sfdisk write failed (filesystem is already shrunk, which is safe)"; }
	if [ "$TEST_MODE" = 1 ]; then
		truncate -s "$NEW_BYTES" "$PART"   # emulate the kernel's new partition size
	else
		partx -u "$DISK" 2>/dev/null || true
		udevadm settle 2>/dev/null || true
	fi
	check_table "$P7_SIZE_NEW"

	say "final check"
	run_logged final "$NTFSRESIZE" --info --force "$PART" || die "final ntfsresize --info failed"
	grep -q "Current device size: $NEW_BYTES" "$LOG/final.log" || die "device size is not $NEW_BYTES"
	if [ "$TEST_MODE" != 1 ]; then
		mkdir -p /run/wincheck
		if mount -t ntfs3 -o ro "$PART" /run/wincheck; then
			df -h /run/wincheck | tail -1; umount /run/wincheck
		else
			echo "(read-only ntfs3 mount refused; see dmesg. Windows chkdsk will still run.)"
		fi
	fi
	say "DONE. NTFS and partition 7 are now $((NEW_BYTES / 1073741824)) GiB."
	echo "The volume is marked for chkdsk: boot Windows next and let chkdsk finish"
	echo "(it may reboot once). Free space now: sectors $((P7_START + P7_SIZE_NEW)) to 497786879."
	;;
*)
	echo "usage: $0 check|commit" >&2; exit 2 ;;
esac
