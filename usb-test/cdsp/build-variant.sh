#!/usr/bin/env bash
# build-variant.sh INSTALLED.dtb OUT.dtb : append the CDSP fragment to a tree
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd); tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
dtc -q -I dtb -O dts -o "$tmp/base.dts" "$1"
cat "$tmp/base.dts" "$here/cdsp-fragment.dtsi" > "$tmp/out.dts"
dtc -q -I dts -O dtb -o "$2" "$tmp/out.dts"
