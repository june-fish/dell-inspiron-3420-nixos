#!/usr/bin/env bash
# Refuses text that is about to be published (release notes, the release
# check report) if it looks like it contains personal information:
#
#   tools/release/notes.sh v2026.12.0 | tools/release/privacy-check.sh
#   tools/release/privacy-check.sh notes.md
#
# Looks for e-mail addresses, home directories, Tailscale and private LAN
# addresses, Tailscale host names and keys, access tokens, private keys
# and password assignments. RELEASE_PRIVATE_PATTERNS adds extended regular
# expressions of your own, one per line (names, host names); keep them in a
# repository secret or your environment, never in a file in this
# repository. Prints each finding's line number and kind and exits 1; exits
# 0 when there is none. Only line numbers and the kind of finding are
# printed, never the matching text: in CI the log is public.
set -euo pipefail

[ $# -le 1 ] || { echo "usage: ${0##*/} [FILE]" >&2; exit 2; }
text=$(cat -- "${1:--}")
# notes.sh puts a zero-width space after every @ so that GitHub makes no
# mention of it; look through that.
text=${text//@&#8203;/@}

oct='(25[0-5]|2[0-4][0-9]|1[0-9][0-9]|[1-9]?[0-9])'
patterns=(
  "e-mail address|[A-Za-z0-9._%+-]+@[A-Za-z0-9-]+(\.[A-Za-z0-9-]+)*\.[A-Za-z]{2,}"
  "home directory|(/home/|/Users/|/root/|[A-Za-z]:\\\\Users\\\\)[A-Za-z0-9._-]+"
  "Tailscale address|(^|[^0-9.])100\.(6[4-9]|[7-9][0-9]|1[01][0-9]|12[0-7])\.$oct\.$oct([^0-9]|$)"
  "private LAN address|(^|[^0-9.])(10\.$oct|192\.168|172\.(1[6-9]|2[0-9]|3[01]))\.$oct\.$oct([^0-9]|$)"
  "Tailscale host name or key|\.ts\.net([^A-Za-z0-9-]|$)|tskey-[A-Za-z0-9-]+"
  "access token|gh[pousr]_[A-Za-z0-9]{20,}|github_pat_[A-Za-z0-9_]{20,}|eyJ[A-Za-z0-9_-]{20,}\.[A-Za-z0-9_-]{10,}"
  "private key|-----BEGIN [A-Z ]*PRIVATE KEY-----|ssh-(ed25519|rsa|ecdsa)[A-Za-z0-9-]* AAAA"
  "password|(password|passwd|passphrase)[[:space:]]*[:=][[:space:]]*[^[:space:]]+"
)
if [ -n "${RELEASE_PRIVATE_PATTERNS:-}" ]; then
  while IFS= read -r p; do
    [ -z "$p" ] || patterns+=("pattern from RELEASE_PRIVATE_PATTERNS|$p")
  done <<<"$RELEASE_PRIVATE_PATTERNS"
fi

found=0
for entry in "${patterns[@]}"; do
  what=${entry%%|*}
  re=${entry#*|}
  if hits=$(printf '%s\n' "$text" | grep -niE -- "$re"); then
    found=1
    while IFS= read -r h; do
      # Only the line number and the kind: the log of a public repository's
      # workflow run is public too, so the match itself is not repeated.
      echo "${0##*/}: line ${h%%:*}: $what" >&2
    done <<<"$hits"
  fi
done
if [ "$found" = 1 ]; then
  if [ -n "${GITHUB_ACTIONS:-}" ]; then
    echo "::error::The text to publish looks like it contains personal information; see the log."
  fi
  exit 1
fi
echo "${0##*/}: nothing that looks personal"
