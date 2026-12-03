#!/usr/bin/env bash
# Populate a release-specific directory on the VM. The caller supplies the validated manifest environment.
set -euo pipefail
dest=${1:?model directory}
: "${MODEL_REPO:?}" "${MODEL_FILE:?}" "${MODEL_REV:?}" "${MODEL_SHA256:?}"
mkdir -p "$dest"
if [ -f "$dest/model.gguf" ] && echo "$MODEL_SHA256  $dest/model.gguf" | sha256sum --check --status; then exit 0; fi
temp=$(mktemp "$dest/.model.XXXXXXXX")
trap 'rm -f "$temp"' EXIT
curl -fLsS --retry 3 "https://huggingface.co/$MODEL_REPO/resolve/$MODEL_REV/$MODEL_FILE" -o "$temp"
echo "$MODEL_SHA256  $temp" | sha256sum --check --status
chmod 0444 "$temp"
mv "$temp" "$dest/model.gguf"
