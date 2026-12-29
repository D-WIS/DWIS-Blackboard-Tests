#!/usr/bin/env bash
# Packs the deploy folder as the zip a user downloads from the release page (decision D-95 of the design repository):
#
#   ./package.sh VERSION [OUTPUT_DIR]      writes OUTPUT_DIR/dwis-blackboard-rig-VERSION.zip (default: the current folder)
#
# The zip holds one folder, dwis-blackboard-rig-VERSION/, with what a user needs and nothing else: compose.yaml,
# lab.yaml, .env with DWIS_VERSION set to VERSION, make-secrets.sh, wait.sh and README.md. The draft for the Docker
# manager, this script and a secrets folder are left out. The release workflow starts the Blackboard from the unpacked
# zip before it attaches it to the release, so what a user downloads is what was tested. Needs zip.
set -euo pipefail

version="${1:?usage: package.sh VERSION [OUTPUT_DIR]}"
out="$(mkdir -p "${2:-.}" && cd "${2:-.}" && pwd)"
here="$(cd "$(dirname "$0")" && pwd)"
name="dwis-blackboard-rig-${version}"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

mkdir "$work/$name"
for file in compose.yaml lab.yaml .env make-secrets.sh wait.sh README.md; do
  cp "$here/$file" "$work/$name/$file"
done
# The version of the four images: the release this zip belongs to.
sed -i "s/^DWIS_VERSION=.*/DWIS_VERSION=${version}/" "$work/$name/.env"
grep -q "^DWIS_VERSION=${version}\$" "$work/$name/.env" || { echo "DWIS_VERSION not found in .env"; exit 1; }
chmod 755 "$work/$name/make-secrets.sh" "$work/$name/wait.sh"

rm -f "$out/$name.zip"
(cd "$work" && zip -qr "$out/$name.zip" "$name")
echo "$out/$name.zip"
