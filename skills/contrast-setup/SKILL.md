---
name: contrast-setup
description: Map this workspace's modules to Contrast application IDs. Run before any other contrast skill. Produces .contrast/config.json plus a verification report. Use when starting work in an unfamiliar repository, when another contrast skill reports missing config, or when the user asks to "set up Contrast" / "connect this repo to Contrast".
---

# contrast-setup

Runs `contrast-recon` and `contrast-resolver` over the current workspace, maps each discovered module to a Contrast application ID, and persists the mapping to `.contrast/config.json`. Every run produces a verification report at `.contrast/setup-verification.md` that the user (and downstream skills) can audit.

## When to run

- The workspace has no `.contrast/config.json`
- `.contrast/config.json` is older than the current commit (modules may have shifted)
- `contrast-inspect` or `contrast-fix` reports missing or stale config
- User explicitly requests setup

## Preconditions

- Docker is running locally
- Contrast credentials exported in the shell that invokes the skill:
  - `CONTRAST_HOST_NAME`
  - `CONTRAST_API_KEY`
  - `CONTRAST_AUTH_TOKEN`
  - `CONTRAST_ORG_ID`

  Copy the plugin's `.env.example` to `.env`, fill in your values, then `source .env` before running. See the plugin README for the full env reference. The setup script fails fast (exit non-zero) if any required var is unset.

## Determinism (mandatory)

MCP tool parameters in this skill are **canonical, not illustrative**. Call the tools with exactly the arguments written below — do not add, remove, or adjust filters based on your own judgment. Two runs against the same workspace and the same Contrast state must produce identical output artifacts, **barring per-run timestamp fields** (which are intentionally wall-clock). If a parameter needs to change, update this SKILL.md first, not the call at runtime.

## Security: sensitive data handling (mandatory)

Two classes of sensitive data flow through this skill. Both must be protected.

### Credentials

`CONTRAST_API_KEY`, `CONTRAST_SERVICE_KEY`, `CONTRAST_AUTH_TOKEN`, and similar are secrets. **Never** echo, `printenv`, print, or log their values — even when verifying they're set. Use presence checks only:

- ✓ `[ -n "$CONTRAST_API_KEY" ]` — exit code tells you present/absent
- ✓ `env | awk -F= '/^CONTRAST_/{print $1}'` — variable names only, no values
- ✗ `printenv CONTRAST_API_KEY` — prints the value
- ✗ `echo "$CONTRAST_API_KEY"` — prints the value

If a credential is missing, reference it by the variable name (`CONTRAST_API_KEY`) in any message — never include the value.

### Application data from MCP responses

MCP tools return payloads that can contain cookies, bearer tokens, session identifiers, internal URLs, user identifiers, and captured HTTP request/response traces (notably the `httpRequest` field on vulnerabilities). These are NOT Contrast credentials — they're your application's sensitive data, often equally critical.

- **Never paste `httpRequest` or full HTTP trace fields verbatim** into chat, logs, or verification reports.
- **Summarize, don't dump.** For a captured request, record method + path + a redaction marker (e.g., `GET /api/user-search?name=<redacted>`). Drop headers entirely unless the user explicitly asks.
- **Never embed raw MCP response bodies** in verification reports. Record the specific fields you asserted on (`vulnID`, `lastSeenAt`, `status`) — not the full response.
- When in doubt, redact. The verification report is an audit trail, not a debug dump.

These rules apply equally across chat, `.contrast/*.md` reports, commit messages, and any file inside the workspace.

## Steps

1. **Run the discovery pipeline.** Invoke the bundled `scripts/run.sh` (path is relative to this skill directory). Pass the workspace to scan as the first argument, or rely on `$PWD`:
   ```bash
   <skill-dir>/scripts/run.sh /path/to/workspace
   ```
   The script runs `contrast-recon` against the workspace and writes the manifest to `<workspace>/.contrast/recon.json`. It then feeds that manifest into `contrast-resolver` to map modules to Contrast application IDs, writing to `<workspace>/.contrast/config.json`.

2. **Parse the result.** `config.json` contains one `resolution` object per module recon found. Fields: `moduleName`, `modulePath`, `appName`, `appId`, `confidence`, `method` (`DETERMINISTIC` | `HEURISTIC` | null). Unresolved modules have `appId: null` — they are kept, not dropped. `recon.json` carries ecosystem metadata (`language`, `buildSystem`) for each module, used by downstream skills' Tier-4 verification.

3. **Run verification** (see below). Write the report to `.contrast/setup-verification.md`.

4. **Summarize to the user.** Report: total modules, resolved count, unresolved count, confidence distribution. List unresolved modules by name + path so the user knows what to fix manually.

## Verification (required)

Verification must be executable, not judgmental. Every assertion below includes observed values in the report — even passing ones — to provide an audit trail.

### Tier 1 — MCP round-trip (primary, ecosystem-agnostic)

For each resolution with non-null `appId`, call the Contrast MCP tool with **exactly** these parameters:
```
search_applications({
  name: "<appName>",
  pageSize: 100
})
```
Paginate by incrementing `page` until `hasMorePages == false`. Scan collected `items[]` for a match on `appID == resolution.appId`.

- **Check:** each resolved app exists in the platform
- **Expected:** an item exists where `appID == resolution.appId`
- **Record:** observed `appID`, observed `name`, `lastSeenAt` (for freshness sanity)

### Tier 2 — Filesystem / JSON deltas

- **Check:** `.contrast/config.json` exists and has `mtime > run_start`
- **Check:** `jq '.summary.totalCount'` equals `jq '.resolutions | length'` (self-consistency)
- **Check:** `jq '.summary.resolved'` equals count of resolutions where `.appId != null`
- **Check:** no duplicate `(moduleName, modulePath)` pairs
- **Record:** observed counts for every check

### Tier 3 — Recon re-run (stability check, optional)

Re-run recon only (no resolver) against the workspace. Compare the module set to the one in config. If the set differs, flag instability. This guards against workspace mutations mid-run.

### Tier 4 — Ecosystem-specific (last resort, optional)

Skipped for setup. Setup does not execute user code.

## Grading rules (strict)

- Treat zero-failure reports with suspicion. Run at least one negative-case check (e.g., that an intentionally-bogus app name does NOT appear in MCP results).
- Never explain away a failing assertion. Record observed value as-is.
- Never reinterpret an assertion to make it pass.
- If any Tier 1 check fails, the skill's overall status is FAIL, regardless of Tier 2.

## Output artifacts

- `.contrast/recon.json` — the recon manifest (modules + ecosystem metadata; see `CONTRACTS.md`)
- `.contrast/config.json` — the resolver manifest (module → appId mappings; see `CONTRACTS.md`)
- `.contrast/setup-verification.md` — the verification report (see `CONTRACTS.md`)

## User-facing communication

The verification report (`.contrast/setup-verification.md`) is the audit trail — keep it rigorous. The terminal output during a run is for humans reading along: speak plainly, no rubric jargon in chat.

### Narrate these beats

1. Starting — "Looking at this repo for modules Contrast can cover..."
2. Pipeline done — "Found N modules. Mapped to Contrast apps: [list app names]."
3. Unresolved (if any) — "Couldn't match X modules: [list names]. Fix by adding `contrastAppName:` to their `contrast_security.yaml`."
4. Verification — "Confirmed with Contrast: each mapped app exists and matches."
5. Done — "Setup complete. Config saved. Full report: `.contrast/setup-verification.md`."

### Translations (report → chat)

| In the report | In chat |
|---|---|
| "Tier-1 MCP round-trip PASS" | "Confirmed with Contrast." |
| "confidence=1.0, method=DETERMINISTIC" | "Exact match." |
| "confidence=0.75, method=HEURISTIC" | "Best-guess match (75% confidence)." |
| "1 modules, 0 resolved, 1 unresolved" | "Found one module but couldn't match it to a Contrast app." |

Do not echo tier numbers, UUIDs, or symmetric-diff jargon in chat. Those belong in the report.

## Scripts

- `scripts/run.sh` — wraps the recon → resolver docker pipeline, writes `.contrast/config.json`

## Failure modes

- **Docker not running** → surface clearly to the user, do not retry
- **Missing creds** → direct the user to source the .env file above
- **Zero modules found** → not a failure; recon returns empty `modules[]`. Report "no recognized modules in this workspace" and exit successfully with empty config
- **All modules unresolved** → not a crash; write config with null appIds, flag in verification, suggest user review `contrastAppName` fields in their `contrast_security.yaml`
