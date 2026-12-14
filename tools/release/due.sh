#!/usr/bin/env bash
# Is a release due? Compares a ref (default HEAD) with the last release tag
# contained in it, sorts what changed into the categories of
# docs/RELEASING.md, and prints a Markdown report with the verdict and the
# next version number. Reads only; never tags anything.
#
#   tools/release/due.sh [--ref REF] [--min-days N] [--lock-days N]
#                        [--today YYYY-MM-DD] [--outputs FILE] [--exit-code]
#
#   --min-days N   kernel/hardware/image changes make a release due once the
#                  last one is at least N days old (default 0: at once, so the
#                  daily check releases them the next morning)
#   --lock-days N  a nixpkgs (flake.lock) bump alone makes one due after N
#                  days (default 7)
#   --today DATE   pretend it is DATE (UTC), for the age and the version
#   --outputs FILE append key=value lines (due, reason, last_tag,
#                  next_version, ...) to FILE, e.g. "$GITHUB_OUTPUT"
#   --exit-code    exit 10 when a release is due (default: exit 0 either
#                  way; 2 is always an error)
set -euo pipefail

here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
# shellcheck source=tools/release/lib.sh
. "$here/lib.sh"

ref=HEAD
min_days=0
lock_days=7
today=
outputs=
exit_code=0
while [ $# -gt 0 ]; do
  case $1 in
    --ref) ref=${2:?}; shift 2 ;;
    --min-days) min_days=${2:?}; shift 2 ;;
    --lock-days) lock_days=${2:?}; shift 2 ;;
    --today) today=${2:?}; shift 2 ;;
    --outputs) outputs=${2:?}; shift 2 ;;
    --exit-code) exit_code=1; shift ;;
    -h | --help) sed -n '2,/^set -euo/{/^set -euo/!s/^# \{0,1\}//p}' "$0"; exit 0 ;;
    *) die "unknown argument: $1" ;;
  esac
done
case $min_days$lock_days in *[!0-9]*) die "--min-days and --lock-days take whole numbers" ;; esac

cd "$(git rev-parse --show-toplevel)"
head=$(git rev-parse --verify --quiet "$ref^{commit}") || die "no such commit: $ref"
if [ -n "$today" ]; then
  now=$(date -u -d "$today" +%s) || die "bad --today: $today"
else
  now=$(date -u +%s)
fi
month=$(date -u -d "@$now" +%Y.%m)

last=$(previous_release "$head")
url=$(repo_url)
find_kernel_git

# --- what changed -----------------------------------------------------------

n_kernel=0 n_hardware=0 n_image=0 n_lock=0 n_status=0 n_other=0
kernel_changed=false hardware_changed=false image_changed=false lock_changed=false
days=
last_date=
commits=0
commits_nomerge=0
kernel_old=
kernel_new=$(kernel_commit "$head")
kernel_url=$(kernel_repo_url "$head")
nixpkgs_old=
nixpkgs_new=$(nixpkgs_rev "$head")
# The paths whose changes end up in the image or the hardware module.
relevant=(linux nix modules usb-test ucm images flake.nix flake.lock)

if [ -n "$last" ]; then
  last_ts=$(git for-each-ref --format='%(creatordate:unix)' "refs/tags/$last")
  last_date=$(date -u -d "@$last_ts" +%F)
  days=$(((now - last_ts) / 86400))
  if [ "$days" -lt 0 ]; then days=0; fi
  commits=$(git rev-list --count "$last..$head")
  commits_nomerge=$(git rev-list --count --no-merges "$last..$head")
  kernel_old=$(kernel_commit "$last")
  nixpkgs_old=$(nixpkgs_rev "$last")
  while IFS= read -r path; do
    case $path in
      linux | nix/kernel.nix) n_kernel=$((n_kernel + 1)) ;;
      modules/* | usb-test/* | ucm/*) n_hardware=$((n_hardware + 1)) ;;
      images/* | nix/* | flake.nix) n_image=$((n_image + 1)) ;;
      flake.lock) n_lock=$((n_lock + 1)) ;;
      STATUS.md) n_status=$((n_status + 1)) ;;
      *) n_other=$((n_other + 1)) ;;
    esac
  done < <(git diff --name-only "$last" "$head")
  if [ "$n_kernel" -gt 0 ]; then kernel_changed=true; fi
  if [ "$n_hardware" -gt 0 ]; then hardware_changed=true; fi
  if [ "$n_image" -gt 0 ]; then image_changed=true; fi
  if [ "$nixpkgs_old" != "$nixpkgs_new" ]; then lock_changed=true; fi
fi

# --- verdict ----------------------------------------------------------------

due=false
due_from=
if [ -z "$last" ]; then
  due=true
  reason="there is no release yet"
elif $kernel_changed || $hardware_changed || $image_changed; then
  what=()
  if $kernel_changed; then what+=(kernel); fi
  if $hardware_changed; then what+=("hardware support"); fi
  if $image_changed; then what+=(image); fi
  list=$(printf '%s, ' "${what[@]}")
  list=${list%, }
  if [ "$days" -ge "$min_days" ]; then
    due=true
    reason="$list changed and the last release is $days days old (minimum $min_days)"
  else
    due_from=$(date -u -d "@$((last_ts + min_days * 86400))" +%F)
    reason="$list changed, but the last release is only $days days old; due from $due_from"
  fi
elif $lock_changed; then
  if [ "$days" -ge "$lock_days" ]; then
    due=true
    reason="nixpkgs was updated and the last release is $days days old (minimum $lock_days for a nixpkgs bump alone)"
  else
    due_from=$(date -u -d "@$((last_ts + lock_days * 86400))" +%F)
    reason="only nixpkgs was updated; due from $due_from"
  fi
elif [ "$commits" -eq 0 ]; then
  reason="nothing has changed since $last"
else
  reason="only documentation, tools or CI changed since $last"
fi

# Next version: this month's counter, one past the highest final release of
# the month (anywhere in the repository, not only below $ref).
n=$(git tag --list "v$month.*" | grep -E "$RELEASE_FINAL_RE" | sed 's/.*\.//' | sort -n | tail -n 1 || true)
if [ -n "$n" ]; then next="v$month.$((n + 1))"; else next="v$month.0"; fi

# --- report -----------------------------------------------------------------

short() { printf '%.12s' "$1"; }
files() { if [ "$1" -eq 0 ]; then echo no; elif [ "$1" -eq 1 ]; then echo "1 file"; else echo "$1 files"; fi; }

if $due; then echo "# Release check: a release is due"; else echo "# Release check: no release due"; fi
echo
echo "- Checked: \`$(short "$head")\` ($(git log -1 --format=%s "$head" | md_escape)), $(date -u -d "@$now" +%F)"
if [ -n "$last" ]; then
  echo "- Last release: [$last]($url/releases/tag/$last), $last_date, $days days ago"
  echo "- Commits since: $commits ($commits_nomerge without merges)"
else
  echo "- Last release: none"
fi
echo "- Verdict: **$(if $due; then echo due; else echo not due; fi)**: $reason"
echo "- Next version: \`$next\`"

if [ -n "$last" ]; then
  echo
  echo "## Changes since $last"
  echo
  echo "| What | Changed | Counts towards a release |"
  echo "|---|---|---|"
  if [ "$kernel_old" != "$kernel_new" ]; then
    kc="\`$(short "$kernel_old")\` to \`$(short "$kernel_new")\`"
    n_commits=$(kernel_log "$kernel_old" "$kernel_new" "$kernel_url" 2>/dev/null | head -n 1) || true
    if [ -n "$n_commits" ]; then kc="$kc, $n_commits commits"; fi
    if [ -n "$kernel_url" ]; then kc="$kc ([compare]($kernel_url/compare/$kernel_old...$kernel_new))"; fi
  elif $kernel_changed; then
    kc="kernel config (nix/kernel.nix)"
  else
    kc=no
  fi
  echo "| Kernel (\`linux\` submodule, \`nix/kernel.nix\`) | $kc | yes, after $min_days days |"
  echo "| Hardware support (\`modules/\`, \`usb-test/\`, \`ucm/\`) | $(files "$n_hardware") | yes, after $min_days days |"
  echo "| Image (\`images/\`, \`nix/\`, \`flake.nix\`) | $(files "$n_image") | yes, after $min_days days |"
  if $lock_changed; then
    lc="\`$(short "$nixpkgs_old")\` to \`$(short "$nixpkgs_new")\`"
  else
    lc=no
  fi
  echo "| nixpkgs (\`flake.lock\`) | $lc | alone: after $lock_days days |"
  echo "| Status page (\`STATUS.md\`) | $(if [ "$n_status" -gt 0 ]; then echo yes; else echo no; fi) | no |"
  echo "| Docs, tools, CI, everything else | $(files "$n_other") | no |"

  max=50
  total=$(git rev-list --count --no-merges "$last..$head" -- "${relevant[@]}")
  if [ "$total" -gt 0 ]; then
    echo
    echo "## Commits that change the kernel, hardware support or image ($total)"
    echo
    # shellcheck disable=SC2016 # the backticks are Markdown
    git log --no-merges --abbrev=12 --max-count="$max" --format='- %s (`%h`)' "$last..$head" -- "${relevant[@]}" | md_escape
    if [ "$total" -gt "$max" ]; then echo "- ... and $((total - max)) more"; fi
  fi
fi

echo
if $due; then
  echo "To cut it: see [docs/RELEASING.md]($url/blob/main/docs/RELEASING.md). Preview the notes with \`tools/release/notes.sh $next\`."
else
  echo "A release can still be cut by hand at any time: [docs/RELEASING.md]($url/blob/main/docs/RELEASING.md)."
fi

if [ -n "$outputs" ]; then
  {
    echo "due=$due"
    echo "reason=$reason"
    echo "last_tag=$last"
    echo "next_version=$next"
    echo "days_since=$days"
    echo "due_from=$due_from"
    echo "commits=$commits"
    echo "kernel_changed=$kernel_changed"
    echo "hardware_changed=$hardware_changed"
    echo "image_changed=$image_changed"
    echo "nixpkgs_changed=$lock_changed"
  } >>"$outputs"
fi

if [ "$exit_code" = 1 ] && $due; then exit 10; fi
exit 0
