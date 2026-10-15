#!/usr/bin/env bash
# Desktop-only end-to-end test of shrink-on-laptop.sh, no root needed.
# Rebuilds a sparse copy of p7 holding the real NTFS metadata (all $MFT,
# system files, index/attribute-list/bitmap attributes; user data absent)
# from the read-only backups, stamps every user-data cluster that the
# shrink must move, runs check + commit against image files, then verifies
# independently: MFT parses, no cluster allocated twice, $Bitmap matches,
# every moved cluster carries its own stamp at its new place.
#   tools/windows-shrink/test/run-image-test.sh [workdir]
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
B=${B:-/home/user/dell3420-windows-backup/2026-10-15-partition-fix}
W=${1:-$(mktemp -d)}
mkdir -p "$W"
echo "work dir $W"
NR=$(nix build --no-link --print-out-paths --impure --expr '
  let pkgs = (builtins.getFlake "nixpkgs").legacyPackages.${builtins.currentSystem};
  in (pkgs.ntfs3g.overrideAttrs (o: { patches = (o.patches or []) ++ [ '"$HERE"'/../ntfs-3g-skip-unused-zero-mft-records.patch ]; })).out')/bin/ntfsresize
zstd -dc "$B/p7-metadata-extents.bin.zst" >"$W/meta.bin"
rm -f "$W/orig.img"; touch "$W/orig.img"
python3 -I -B "$HERE/assemble.py" "$W/orig.img" "$B/p7-metadata-extents.txt" "$W/meta.bin" \
	"$B/p7-first-1MiB.bin" "$B/p7-backup-bootsector.bin" $((385146880 * 512))
rm "$W/meta.bin"
cd "$HERE"
NEW=$(sed -n 's/^P7_SIZE_NEW=\([0-9]*\).*/\1/p' "$HERE/../shrink-on-laptop.sh")
LASTC=$((NEW / 8 - 1))   # last 4 KiB cluster that stays
python3 -I -B stampimg.py "$W/orig.img" "$LASTC" "$B/p7-metadata-extents.txt"
cp --sparse=always "$W/orig.img" "$W/p7.img"
rm -f "$W/disk.img"; truncate -s $((500118192 * 512)) "$W/disk.img"
sfdisk "$W/disk.img" <"$HERE/../partition-table-current.sfdisk" >/dev/null
cp "$HERE"/../{shrink-on-laptop.sh,partition-table-current.sfdisk,ntfs-3g-skip-unused-zero-mft-records.patch} "$W/"
export DISK=$W/disk.img PART=$W/p7.img TEST_MODE=1 NTFSRESIZE=$NR
bash "$W/shrink-on-laptop.sh" commit >"$W/commit.out" 2>&1 || { tail -20 "$W/commit.out"; exit 1; }
grep '^== ' "$W/commit.out"
python3 -I -B verify.py "$W/p7.img" 0
python3 -I -B checkstamps.py "$W/orig.img" "$W/p7.img" "$LASTC" "$B/p7-metadata-extents.txt"
python3 -I -B cmpattrs.py "$W/orig.img" "$W/p7.img"
