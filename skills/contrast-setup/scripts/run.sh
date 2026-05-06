#!/usr/bin/env bash
set -euo pipefail

WORKSPACE="${1:-$PWD}"
OUTPUT_DIR="$WORKSPACE/.contrast"
RECON_FILE="$OUTPUT_DIR/recon.json"
CONFIG_FILE="$OUTPUT_DIR/config.json"

: "${CONTRAST_HOST_NAME:?export this env var before running — see README}"
: "${CONTRAST_API_KEY:?export this env var before running — see README}"
: "${CONTRAST_AUTH_TOKEN:?export this env var before running — see README}"
: "${CONTRAST_ORG_ID:?export this env var before running — see README}"

mkdir -p "$OUTPUT_DIR"

RECON_TMP=""
CONFIG_TMP=""
cleanup() {
  [[ -n "${RECON_TMP}" ]] && rm -f "${RECON_TMP}"
  [[ -n "${CONFIG_TMP}" ]] && rm -f "${CONFIG_TMP}"
}
trap cleanup EXIT

RECON_TMP="$(mktemp "$OUTPUT_DIR/recon.json.XXXXXX")"
CONFIG_TMP="$(mktemp "$OUTPUT_DIR/config.json.XXXXXX")"

docker run --rm -v "$WORKSPACE:/workspace" contrast/contrast-recon:v1.0.26 /workspace > "$RECON_TMP"

docker run --rm -i \
  -e CONTRAST_HOST_NAME \
  -e CONTRAST_API_KEY \
  -e CONTRAST_AUTH_TOKEN \
  -e CONTRAST_ORG_ID \
  --entrypoint contrast-resolver \
  contrast/contrast-recon:v1.0.26 < "$RECON_TMP" > "$CONFIG_TMP"

mv "$RECON_TMP" "$RECON_FILE"
mv "$CONFIG_TMP" "$CONFIG_FILE"

read -r MODULES RESOLVED UNRESOLVED < <(
  python3 -c 'import json, sys; data=json.load(open(sys.argv[1])); s=data["summary"]; print(s["totalCount"], s["resolved"], s["unresolved"])' "$CONFIG_FILE"
)

printf 'setup: %s modules, %s resolved, %s unresolved → .contrast/config.json (+ recon.json)\n' \
  "$MODULES" "$RESOLVED" "$UNRESOLVED" >&2
