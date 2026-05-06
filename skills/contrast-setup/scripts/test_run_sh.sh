#!/usr/bin/env bash
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
RUN_SH="$SCRIPT_DIR/run.sh"

PASS=0
FAIL=0
WORKSPACE=""
MOCK_BIN=""

teardown() { rm -rf "$WORKSPACE" "$MOCK_BIN"; }

setup() {
  WORKSPACE="$(mktemp -d)"
  MOCK_BIN="$(mktemp -d)"
  trap teardown EXIT

  # First docker call (recon): succeeds, emits minimal valid recon JSON
  # Second docker call (resolver): fails — detected by --entrypoint flag
  cat > "$MOCK_BIN/docker" <<'DOCKER'
#!/usr/bin/env bash
for arg in "$@"; do
  [[ "$arg" == "--entrypoint" ]] && exit 1
done
printf '{"$schema":"https://contrastsecurity.com/schemas/contrast-recon/v1","version":"1","timestamp":"2026-01-01T00:00:00Z","repository":{"url":null,"commitSha":null,"branch":null,"committer":null,"runId":null,"workflowId":null},"modules":[]}\n'
DOCKER
  chmod +x "$MOCK_BIN/docker"

  export CONTRAST_HOST_NAME=test.example.com
  export CONTRAST_API_KEY=test-api-key
  export CONTRAST_AUTH_TOKEN=test-auth-token
  export CONTRAST_ORG_ID=test-org-id
}

assert_eq() {
  local desc="$1" expected="$2" actual="$3"
  if [[ "$actual" == "$expected" ]]; then
    printf 'PASS: %s\n' "$desc"
    PASS=$((PASS + 1))
  else
    printf 'FAIL: %s — expected %q, got %q\n' "$desc" "$expected" "$actual"
    FAIL=$((FAIL + 1))
  fi
}

setup

# Run the script — expect failure (resolver mock exits 1)
PATH="$MOCK_BIN:$PATH" bash "$RUN_SH" "$WORKSPACE" 2>/dev/null; EXIT_CODE=$?

assert_eq "exits non-zero on resolver failure" \
  "true" "$([[ $EXIT_CODE -ne 0 ]] && echo true || echo false)"

LEFTOVER_COUNT=$(find "$WORKSPACE/.contrast" -type f 2>/dev/null | wc -l | tr -d ' ')
assert_eq "no temp files left in .contrast after resolver failure" "0" "$LEFTOVER_COUNT"

printf '\nResults: %d passed, %d failed\n' "$PASS" "$FAIL"
[[ $FAIL -eq 0 ]]
