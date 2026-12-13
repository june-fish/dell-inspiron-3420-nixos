#!/usr/bin/env bash
# Compress an image for publishing and write its checksums:
#
#   tools/release/pack.sh IMAGE NAME OUTDIR
#
# writes OUTDIR/NAME.zst and OUTDIR/SHA256SUMS. NAME is the file name the
# decompressed image should have (dell-inspiron-14-3420-live-<version>.img).
#
# GitHub refuses release files of 2 GiB or more. If NAME.zst is larger than
# MAX_ASSET_BYTES (default 1900 MiB) it is split into NAME.zst.part-00,
# -01, ... of at most that size and only the parts are kept;
# `cat NAME.zst.part-* > NAME.zst` joins them. SHA256SUMS lists the parts,
# the whole NAME.zst and the decompressed NAME, so
# `sha256sum -c --ignore-missing SHA256SUMS` checks whichever of them are
# present. What was written is decompressed again and compared with IMAGE
# before the script succeeds.
#
# ZSTD_LEVEL (default 12): the image's payload is an already compressed
# squashfs, so higher levels gain under 1 % (measured: 562 MB at 12, 558 MB
# at 19, of 669 MB). --long=27 is the largest window `zstd -d` accepts
# without extra flags.
set -euo pipefail

[ $# -eq 3 ] || { echo "usage: ${0##*/} IMAGE NAME OUTDIR" >&2; exit 2; }
image=$1 name=$2 out=$3
max=${MAX_ASSET_BYTES:-$((1900 * 1024 * 1024))}
level=${ZSTD_LEVEL:-12}
# GitHub's limit for one release file; no part may reach it.
hard_limit=$((2 * 1024 * 1024 * 1024))

case $name in */* | '' | -*) echo "${0##*/}: bad name: $name" >&2; exit 2 ;; esac
case $max in '' | *[!0-9]*) echo "${0##*/}: MAX_ASSET_BYTES must be a number of bytes" >&2; exit 2 ;; esac
if [ "$max" -lt 1 ] || [ "$max" -ge "$hard_limit" ]; then
  echo "${0##*/}: MAX_ASSET_BYTES must be below 2 GiB ($hard_limit)" >&2
  exit 2
fi
[ -f "$image" ] || { echo "${0##*/}: no such file: $image" >&2; exit 2; }

mkdir -p "$out"
sum_of() { sha256sum | cut -d' ' -f1; }

# The image is usually a symlink into the Nix store, and zstd skips
# symlinks given by name, so it is read from stdin.
raw_sum=$(sum_of <"$image")
raw_size=$(stat -L -c %s "$image")
zstd -q -T0 "-$level" --long=27 <"$image" >"$out/$name.zst"
zst_sum=$(sum_of <"$out/$name.zst")
zst_size=$(stat -c %s "$out/$name.zst")

(
  cd "$out"
  rm -f SHA256SUMS "$name.zst.part-"*
  if [ "$zst_size" -gt "$max" ]; then
    split -b "$max" -d -a 2 "$name.zst" "$name.zst.part-"
    rm "$name.zst"
    sha256sum "$name.zst.part-"* >SHA256SUMS
    back=$(cat "$name.zst.part-"* | zstd -dc | sum_of)
  else
    back=$(zstd -dc <"$name.zst" | sum_of)
  fi
  # The whole compressed file is listed even when only its parts are
  # published: it is what `cat` of the parts must give.
  echo "$zst_sum  $name.zst" >>SHA256SUMS
  echo "$raw_sum  $name" >>SHA256SUMS
  if [ "$back" != "$raw_sum" ]; then
    echo "${0##*/}: what was written does not decompress to the image" >&2
    exit 1
  fi
  sha256sum -c --ignore-missing --quiet SHA256SUMS
  for f in *; do
    if [ "$(stat -c %s "$f")" -ge "$hard_limit" ]; then
      echo "${0##*/}: $f is too large for a GitHub release" >&2
      exit 1
    fi
  done
)

echo "image:      $raw_size bytes"
echo "compressed: $zst_size bytes (zstd -$level --long=27)"
if [ "$zst_size" -gt "$max" ]; then
  echo "split into parts of at most $max bytes:"
fi
ls -l "$out"
