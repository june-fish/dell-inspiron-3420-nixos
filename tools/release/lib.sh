# shellcheck shell=bash
# shellcheck disable=SC2034 # the variables are for the scripts that source this
# Shared by the release scripts (due.sh, notes.sh, check-tag.sh); sourced,
# not run. See docs/RELEASING.md for the scheme these implement.
#
# Everything here reads git only (and, for the kernel submodule when its
# history is not available locally, GitHub's public API). Nothing is ever
# written to the repository: no tags, no commits.

# vYYYY.MM.N, optionally -rcK: year, zero-padded month, a counter from 0
# within the month.
RELEASE_TAG_RE='^v(20[0-9]{2})\.(0[1-9]|1[0-2])\.(0|[1-9][0-9]*)(-rc[1-9][0-9]*)?$'
RELEASE_FINAL_RE='^v(20[0-9]{2})\.(0[1-9]|1[0-2])\.(0|[1-9][0-9]*)$'

# Used when neither GitHub Actions nor the origin remote says where the
# repository lives.
RELEASE_DEFAULT_REPO_URL=https://github.com/june-fish/dell-inspiron-3420-nixos

die() {
  echo "${0##*/}: $*" >&2
  exit 2
}

# Final release tags (no -rc) contained in $1, oldest first.
release_tags() {
  git tag --merged "$1" --list 'v*' |
    grep -E "$RELEASE_FINAL_RE" |
    sed 's/^v//' | sort -t. -k1,1n -k2,2n -k3,3n | sed 's/^/v/' || true
}

# The newest final release tag contained in $1, other than $2. Empty when
# there is none.
previous_release() {
  release_tags "$1" | grep -vxF -- "${2:-}" | tail -n 1 || true
}

# https URL of this repository on GitHub. Never a local path or an ssh
# host alias: only a github.com remote is accepted.
repo_url() {
  local u
  if [ -n "${GITHUB_REPOSITORY:-}" ]; then
    echo "${GITHUB_SERVER_URL:-https://github.com}/$GITHUB_REPOSITORY"
    return
  fi
  u=$(git config --get remote.origin.url 2>/dev/null || true)
  u=$(github_https_url "$u")
  echo "${u:-$RELEASE_DEFAULT_REPO_URL}"
}

# git@github.com:owner/repo.git or https://github.com/owner/repo(.git) to
# https://github.com/owner/repo; empty for anything else.
github_https_url() {
  printf '%s\n' "$1" |
    sed -n -E 's#^(git@github\.com:|ssh://git@github\.com/|https://github\.com/)([A-Za-z0-9_.-]+)/([A-Za-z0-9_.-]+)$#https://github.com/\2/\3#p' |
    sed -E 's#\.git$##'
}

# The kernel submodule's commit recorded in the superproject at $1.
kernel_commit() {
  git rev-parse --verify --quiet "$1:linux" || true
}

# https URL of the kernel repository, from .gitmodules at $1.
kernel_repo_url() {
  local u
  u=$(git config --blob "$1:.gitmodules" --get submodule.linux.url 2>/dev/null || true)
  github_https_url "$u"
}

# Sets KERNEL_GIT to a git command for the kernel repository if there is a
# local one: KERNEL_GIT_DIR, the checked-out submodule, or the
# superproject's .git/modules/linux (which is what a worktree without the
# submodule checked out still has). Empty array otherwise.
KERNEL_GIT=()
find_kernel_git() {
  local top common d
  KERNEL_GIT=()
  top=$(git rev-parse --show-toplevel)
  common=$(cd "$top" && cd "$(git rev-parse --git-common-dir)" && pwd)
  if [ -n "${KERNEL_GIT_DIR:-}" ]; then
    KERNEL_GIT=(git --git-dir="$KERNEL_GIT_DIR")
  elif [ -e "$top/linux/.git" ]; then
    # Only when linux/ is a repository of its own: in an uninitialised
    # submodule directory git -C would find the superproject instead.
    KERNEL_GIT=(git -C "$top/linux")
  else
    d=$common/modules/linux
    if [ -d "$d" ]; then KERNEL_GIT=(git --git-dir="$d"); fi
  fi
}

have_kernel_commit() {
  [ "${#KERNEL_GIT[@]}" -gt 0 ] && "${KERNEL_GIT[@]}" cat-file -e "$1^{commit}" 2>/dev/null
}

# GET a GitHub URL (public data only). RELEASE_OFFLINE=1 disables it.
# GH_TOKEN, when set, is sent to api.github.com only, to get past the
# anonymous rate limit.
github_get() {
  [ -z "${RELEASE_OFFLINE:-}" ] || return 1
  command -v curl >/dev/null || return 1
  local -a auth=()
  local last=${*: -1}
  if [ -n "${GH_TOKEN:-}" ] && [[ $last == https://api.github.com/* ]]; then
    auth=(-H "Authorization: Bearer $GH_TOKEN")
  fi
  curl -fsSL --max-time 30 "${auth[@]}" "$@"
}

# "7.4.0-rc6" from the Makefile of kernel commit $1 (repository URL $2).
# Empty if it cannot be read.
kernel_version() {
  local mk slug
  # The whole file is read (no `head`): under pipefail a reader that stops
  # early turns into a failure of the writer.
  if have_kernel_commit "$1"; then
    mk=$("${KERNEL_GIT[@]}" show "$1:Makefile" 2>/dev/null) || return 0
  else
    slug=${2#https://github.com/}
    [ -n "$slug" ] || return 0
    mk=$(github_get "https://raw.githubusercontent.com/$slug/$1/Makefile" 2>/dev/null) || return 0
  fi
  printf '%s\n' "$mk" | awk -F' *= *' '
    $1 == "VERSION" && v == "" { v = $2 }
    $1 == "PATCHLEVEL" && p == "" { p = $2 }
    $1 == "SUBLEVEL" && s == "" { s = $2 }
    $1 == "EXTRAVERSION" && !e_seen { e = $2; e_seen = 1 }
    END { if (v != "") printf "%s.%s.%s%s\n", v, p, s, e }'
}

# Kernel commits in $1..$2 (repository URL $3). Prints the number of
# commits in the range, merges included, on the first line (empty if
# unknown), then the commits newest first, merges left out, as
# "<12-digit hash> <subject>" lines: subjects only, no authors. At most
# KERNEL_LOG_MAX of them. Returns 1 if the history is not available.
KERNEL_LOG_MAX=${KERNEL_LOG_MAX:-100}
kernel_log() {
  local slug json
  if have_kernel_commit "$1" && have_kernel_commit "$2"; then
    "${KERNEL_GIT[@]}" rev-list --count "$1..$2"
    "${KERNEL_GIT[@]}" log --no-merges --abbrev=12 --format='%h %s' \
      --max-count="$KERNEL_LOG_MAX" "$1..$2"
    return 0
  fi
  slug=${3#https://github.com/}
  [ -n "$slug" ] && command -v jq >/dev/null || return 1
  # One page of the compare API: the first 100 commits of the range.
  json=$(github_get -H 'Accept: application/vnd.github+json' \
    "https://api.github.com/repos/$slug/compare/$1...$2?per_page=100" 2>/dev/null) || return 1
  printf '%s' "$json" | jq -r --argjson max "$KERNEL_LOG_MAX" '
    (.total_commits // "" | tostring),
    ([.commits[] | select((.parents | length) < 2)
      | "\(.sha[0:12]) \(.commit.message | split("\n")[0])"]
     | reverse | .[0:$max] | .[])'
}

# The nixpkgs revision locked in flake.lock at $1.
nixpkgs_rev() {
  local lock
  lock=$(git show "$1:flake.lock" 2>/dev/null) || return 0
  if command -v jq >/dev/null; then
    printf '%s' "$lock" | jq -r '.nodes[.nodes[.root].inputs.nixpkgs].locked.rev // empty'
  else
    printf '%s\n' "$lock" |
      sed -n '/"nixpkgs": {/,/"original"/s/.*"rev": "\([0-9a-f]*\)".*/\1/p' | head -n 1
  fi
}

# Markdown must not be able to break out of a list item: commit subjects
# are single lines already; neutralise what GitHub would turn into a
# mention, a cross-reference or HTML.
md_escape() {
  sed -e 's/&/\&amp;/g' -e 's/</\&lt;/g' -e 's/>/\&gt;/g' \
    -e 's/#\([0-9]\)/#\&#8203;\1/g' -e 's/@/@\&#8203;/g'
}
