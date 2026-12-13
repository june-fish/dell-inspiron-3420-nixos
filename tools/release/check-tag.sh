#!/usr/bin/env bash
# Checks a release tag before anything is built from it:
#
#   tools/release/check-tag.sh TAG [MAIN_REF]
#
# TAG must be vYYYY.MM.N or vYYYY.MM.N-rcK, exist, be an annotated (or
# signed) tag, and point at a commit that is on MAIN_REF (default
# origin/main). Warnings, not errors: a year and month that are not those
# of the tag's date, and a version that is not newer than every other
# release. With --outputs FILE, appends tag=, commit= and prerelease= lines
# to FILE. Run it locally after `git tag` and before `git push`; the
# release workflow runs it first, before the long build.
set -euo pipefail

here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
# shellcheck source=tools/release/lib.sh
. "$here/lib.sh"

outputs=
args=()
while [ $# -gt 0 ]; do
  case $1 in
    --outputs) outputs=${2:?}; shift 2 ;;
    -h | --help) sed -n '2,/^set -euo/{/^set -euo/!s/^# \{0,1\}//p}' "$0"; exit 0 ;;
    *) args+=("$1"); shift ;;
  esac
done
[ "${#args[@]}" -ge 1 ] && [ "${#args[@]}" -le 2 ] || die "usage: check-tag.sh [--outputs FILE] TAG [MAIN_REF]"
tag=${args[0]}
main=${args[1]:-origin/main}

fail() {
  if [ -n "${GITHUB_ACTIONS:-}" ]; then echo "::error::$*"; fi
  echo "${0##*/}: $*" >&2
  exit 1
}
warn() {
  if [ -n "${GITHUB_ACTIONS:-}" ]; then echo "::warning::$*"; fi
  echo "${0##*/}: warning: $*" >&2
}

cd "$(git rev-parse --show-toplevel)"
[[ $tag =~ $RELEASE_TAG_RE ]] ||
  fail "'$tag' is not a release version: expected vYYYY.MM.N or vYYYY.MM.N-rcK, e.g. v2026.12.0"
year_month=${BASH_REMATCH[1]}.${BASH_REMATCH[2]}
git rev-parse --verify --quiet "refs/tags/$tag" >/dev/null || fail "there is no tag $tag"
[ "$(git cat-file -t "refs/tags/$tag")" = tag ] ||
  fail "$tag is a lightweight tag; create it with git tag -s (or -a) so that it has a date and a message"
commit=$(git rev-parse "refs/tags/$tag^{commit}")
git rev-parse --verify --quiet "$main^{commit}" >/dev/null || fail "no such ref: $main"
git merge-base --is-ancestor "$commit" "$main" ||
  fail "$tag points at $(printf '%.12s' "$commit"), which is not on $main; releases are cut from main"

tag_month=$(date -u -d "@$(git for-each-ref --format='%(creatordate:unix)' "refs/tags/$tag")" +%Y.%m)
[ "$tag_month" = "$year_month" ] ||
  warn "$tag was created in $tag_month, not $year_month"
if [[ $tag =~ $RELEASE_FINAL_RE ]]; then
  newest=$(git tag --list 'v*' | grep -E "$RELEASE_FINAL_RE" | sed 's/^v//' |
    sort -t. -k1,1n -k2,2n -k3,3n | tail -n 1)
  [ "v$newest" = "$tag" ] || warn "$tag is not the newest release (v$newest is)"
  prerelease=false
else
  prerelease=true
fi

echo "$tag: ok, commit $(printf '%.12s' "$commit") on $main$(if $prerelease; then echo ', prerelease'; fi)"
if [ -n "$outputs" ]; then
  {
    echo "tag=$tag"
    echo "commit=$commit"
    echo "prerelease=$prerelease"
  } >>"$outputs"
fi
