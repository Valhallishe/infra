#!/usr/bin/env bash
set -euo pipefail

repo=$(cd "$(dirname "$0")/.." && pwd)
result=$(nix build "path:$repo#pl1-mesh" --no-link --print-out-paths)
missing=$(mktemp)
trap 'rm -f "$missing"' EXIT

# Ubuntu has no Nix daemon. Transfer only absent closure paths, unpacking them
# in a temporary directory first so an interrupted copy cannot damage a path
# that is currently in use.
nix-store -qR "$result" | ssh -o BatchMode=yes pl1.sixty9.ru \
  "python3 -c 'import os,sys; sys.stdout.writelines(p for p in sys.stdin if not os.path.exists(p.strip()))'" > "$missing"
if [[ -s $missing ]]; then
  sed 's#^/##' "$missing" | tar -C / -c -T - | ssh -o BatchMode=yes pl1.sixty9.ru \
    'sudo sh -c '\''set -eu; stage=$(mktemp -d /tmp/valhallishe-store.XXXXXXXX); trap "rm -rf \"$stage\"" EXIT; tar -x -C "$stage"; install -d /nix/store; for path in "$stage"/nix/store/*; do target=/nix/store/${path##*/}; test -e "$target" || mv "$path" "$target"; done'\'''
fi
ssh -o BatchMode=yes pl1.sixty9.ru "sudo $result/bin/pl1-mesh-switch"
