#!/usr/bin/env bash
# Release notes for a version, as Markdown on stdout. Run it before tagging
# to see what the release will say:
#
#   tools/release/notes.sh VERSION [--commit REF] [--assets DIR]
#
# If the tag VERSION exists, the notes are for the commit it points at and
# the body of the tag's message (everything after its first line) is
# included as the hand-written part. Otherwise they are a preview for REF
# (default HEAD). --assets DIR: the directory pack.sh wrote; the download
# instructions then name the real files (and the parts, if it was split).
#
# What goes in: the version, commit, kernel version and commit, nixpkgs
# revision, and the subjects of the commits since the previous release,
# here and in the kernel submodule. Subjects only: no commit bodies, no
# author names or addresses. Reads only; never tags anything.
set -euo pipefail

here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
# shellcheck source=tools/release/lib.sh
. "$here/lib.sh"

version=
commit=
assets=
while [ $# -gt 0 ]; do
  case $1 in
    --commit) commit=${2:?}; shift 2 ;;
    --assets) assets=${2:?}; shift 2 ;;
    -h | --help) sed -n '2,/^set -euo/{/^set -euo/!s/^# \{0,1\}//p}' "$0"; exit 0 ;;
    -*) die "unknown argument: $1" ;;
    *) [ -z "$version" ] || die "one version only"; version=$1; shift ;;
  esac
done
[ -n "$version" ] || die "usage: notes.sh VERSION [--commit REF] [--assets DIR]"
[[ $version =~ $RELEASE_TAG_RE ]] || die "$version is not vYYYY.MM.N or vYYYY.MM.N-rcK"
if [ -n "$assets" ]; then assets=$(cd "$assets" && pwd); fi

cd "$(git rev-parse --show-toplevel)"
highlights=
if git rev-parse --verify --quiet "refs/tags/$version" >/dev/null; then
  [ -z "$commit" ] || die "$version is a tag already; --commit does not apply"
  head=$(git rev-parse "refs/tags/$version^{commit}")
  if [ "$(git cat-file -t "refs/tags/$version")" = tag ]; then
    # The tag message minus its first line and minus any signature.
    highlights=$(git for-each-ref --format='%(contents:body)' "refs/tags/$version" |
      sed -e '/^-----BEGIN [A-Z ]*SIGNATURE-----$/,$d')
  fi
else
  head=$(git rev-parse --verify --quiet "${commit:-HEAD}^{commit}") || die "no such commit: ${commit:-HEAD}"
fi

prev=$(previous_release "$head" "$version")
url=$(repo_url)
find_kernel_git
kernel_new=$(kernel_commit "$head")
kernel_url=$(kernel_repo_url "$head")
kernel_ver=$(kernel_version "$kernel_new" "$kernel_url")
nixpkgs=$(nixpkgs_rev "$head")
image=dell-inspiron-14-3420-live-$version.img
short() { printf '%.12s' "$1"; }

echo "NixOS live USB image for the Dell Inspiron 14 3420 (Qualcomm SC8180XP)."
echo "What works and what does not: [STATUS.md]($url/blob/$version/STATUS.md)."
if [[ $version == *-rc* ]]; then
  echo
  echo "This is a release candidate: a test build, not the recommended download."
fi
if [ -n "${highlights//[[:space:]]/}" ]; then
  echo
  printf '%s\n' "$highlights"
fi

echo
echo "| | |"
echo "|---|---|"
echo "| Version | $version |"
echo "| Commit | [\`$(short "$head")\`]($url/commit/$head) |"
k="Linux ${kernel_ver:-(version unknown)} with this project's patches"
if [ -n "$kernel_url" ]; then k="$k, [\`$(short "$kernel_new")\`]($kernel_url/commits/$kernel_new)"; else k="$k, \`$(short "$kernel_new")\`"; fi
echo "| Kernel | $k |"
echo "| nixpkgs | nixos-unstable [\`$(short "$nixpkgs")\`](https://github.com/NixOS/nixpkgs/commit/$nixpkgs) |"
if [ -n "$prev" ]; then
  echo "| Previous release | [$prev]($url/releases/tag/$prev) ([compare]($url/compare/$prev...$version)) |"
else
  echo "| Previous release | none: this is the first |"
fi

# --- install ----------------------------------------------------------------

echo
echo "## Install"
echo
echo "Download every file of this release into one directory, then:"
echo
echo '```sh'
parts=()
if [ -n "$assets" ]; then
  while IFS= read -r f; do parts+=("${f##*/}"); done < <(find "$assets" -maxdepth 1 -name "$image.zst.part-*" | sort)
fi
if [ "${#parts[@]}" -gt 0 ]; then
  echo "sha256sum -c --ignore-missing SHA256SUMS    # the parts"
  echo "cat $image.zst.part-* > $image.zst"
  echo "sha256sum -c --ignore-missing SHA256SUMS    # the parts and the joined file"
else
  echo "sha256sum -c --ignore-missing SHA256SUMS"
fi
echo "zstd -d $image.zst"
echo "sudo dd if=$image of=/dev/sdX bs=4M conv=fsync status=progress"
echo '```'
echo
if [ "${#parts[@]}" -gt 0 ]; then
  echo "The compressed image is larger than GitHub allows for one file, so it is"
  echo "split into ${#parts[@]} parts; \`cat\` joins them again."
fi
echo "\`/dev/sdX\` is the USB stick; everything on it is lost. \`SHA256SUMS\` also"
echo "lists the decompressed image, so the same \`sha256sum\` command checks it"
echo "after \`zstd -d\`. Booting the stick, what the image contains and what it"
echo "needs from the machine: [README]($url/blob/$version/README.md#prebuilt-images)."
if [ -n "$assets" ]; then
  echo
  echo "| File | Size |"
  echo "|---|---|"
  while IFS= read -r f; do
    echo "| \`${f##*/}\` | $(stat -c %s "$f" | numfmt --to=iec-i --suffix=B) |"
  done < <(find "$assets" -maxdepth 1 -type f | sort)
fi

# --- changes ----------------------------------------------------------------

max=100
relevant=(linux nix modules usb-test ucm images flake.nix flake.lock)
echo
if [ -z "$prev" ]; then
  echo "## Changes"
  echo
  echo "First release: there is no earlier one to compare with. The history is"
  echo "in the [commit log]($url/commits/$version) and, for the kernel, in"
  echo "[its repository](${kernel_url:-$url}/commits/$kernel_new)."
  exit 0
fi

echo "## Changes since $prev"
kernel_old=$(kernel_commit "$prev")
nixpkgs_old=$(nixpkgs_rev "$prev")
echo
echo "### Kernel"
echo
if [ "$kernel_old" = "$kernel_new" ]; then
  echo "Unchanged."
else
  cmp=
  if [ -n "$kernel_url" ]; then cmp=" ([compare]($kernel_url/compare/$kernel_old...$kernel_new))"; fi
  if klog=$(kernel_log "$kernel_old" "$kernel_new" "$kernel_url" 2>/dev/null); then
    total=$(head -n 1 <<<"$klog")
    echo "\`$(short "$kernel_old")\` to \`$(short "$kernel_new")\`${total:+, $total commits (merges are not listed)}$cmp:"
    echo
    shown=0
    while read -r h s; do
      [ -n "$h" ] || continue
      echo "- $(printf '%s' "$s" | md_escape) (\`$h\`)"
      shown=$((shown + 1))
    done < <(tail -n +2 <<<"$klog")
    if [ "$shown" -ge "$KERNEL_LOG_MAX" ]; then echo "- ... (the first $KERNEL_LOG_MAX; the rest is in the compare view)"; fi
  else
    echo "\`$(short "$kernel_old")\` to \`$(short "$kernel_new")\`$cmp."
  fi
fi
if [ "$nixpkgs_old" != "$nixpkgs" ]; then
  echo
  echo "### nixpkgs"
  echo
  echo "\`$(short "$nixpkgs_old")\` to \`$(short "$nixpkgs")\` ([compare](https://github.com/NixOS/nixpkgs/compare/$nixpkgs_old...$nixpkgs))."
fi

list() { # heading, then git log path arguments
  local heading=$1 total
  shift
  total=$(git rev-list --count --no-merges "$prev..$head" -- "$@")
  [ "$total" -gt 0 ] || return 0
  echo
  echo "### $heading"
  echo
  # shellcheck disable=SC2016 # the backticks are Markdown
  git log --no-merges --abbrev=12 --max-count="$max" --format='- %s (`%h`)' "$prev..$head" -- "$@" | md_escape
  if [ "$total" -gt "$max" ]; then echo "- ... and $((total - max)) more in the [compare view]($url/compare/$prev...$version)"; fi
}
list "Hardware support and image" "${relevant[@]}"
exclude=()
for p in "${relevant[@]}"; do exclude+=(":(exclude)$p"); done
list "Documentation, tools and CI" . "${exclude[@]}"
