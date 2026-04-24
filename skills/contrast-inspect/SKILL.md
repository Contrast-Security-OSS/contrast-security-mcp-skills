---
name: contrast-inspect
description: Pull the latest Contrast vulnerabilities for the apps mapped in this workspace. Caches findings to .contrast/findings.json and produces a verification report. Use when listing vulnerabilities, prioritizing remediation, or before contrast-fix. Requires .contrast/config.json — if missing, invoke contrast-setup first.
---

# contrast-inspect

For every resolved application in `.contrast/config.json`, queries the Contrast MCP server for current vulnerabilities and persists them to `.contrast/findings.json`. Every run produces `.contrast/inspect-verification.md`.

## When to run

- User asks to list vulnerabilities for this repo
- `.contrast/findings.json` is missing or stale
- Before `contrast-fix`
- After a remediation, to confirm the finding list changed

## Preconditions

- `.contrast/config.json` exists and has at least one resolution with non-null `appId`. If missing, **invoke `contrast-setup` first, then retry** — do not fail.
- MCP server `contrast` is configured and reachable in this runtime.

## Determinism (mandatory)

MCP tool parameters in this skill are **canonical, not illustrative**. Call the tools with exactly the arguments written below — do not add, remove, or adjust filters based on your own judgment. Two runs against the same workspace and the same Contrast state must produce identical `findings.json`, **barring per-run timestamp fields** (which are intentionally wall-clock). If a parameter needs to change, update this SKILL.md first, not the call at runtime.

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

1. **Load config.** Read `.contrast/config.json`. Collect the set of `(appId, appName)` pairs where `appId != null`.

2. **Record baseline.** If `.contrast/findings.json` already exists, read it and record `baseline_count` per `appId`. Otherwise baseline is 0.

3. **Query each app.** For each resolved app, call the MCP tool with **exactly** these parameters (canonical — do not narrow or widen):
   ```
   search_app_vulnerabilities({
     appId: "<uuid>",
     pageSize: 100,
     severities: "CRITICAL,HIGH,MEDIUM,LOW,NOTE",
     statuses: "Reported,Suspicious,Confirmed"
   })
   ```
   All five severities (including NOTE) and all three active statuses. Paginate until `hasMorePages == false` by incrementing `page`. Collect all `items` into a flat list tagged with the `appId` that returned them.

4. **Rank.** Sort findings by:
   1. `severity` — CRITICAL > HIGH > MEDIUM > LOW > NOTE
   2. **Code-sink priority** — within the same severity, prefer findings whose `type` indicates a code-level vulnerability over configuration-only findings.
      - Code-sink types (rank higher): `sql-injection`, `xss` / `reflected-xss` / `stored-xss`, `cmd-injection` / `command-injection`, `path-traversal`, `xxe`, `ssrf`, `ldap-injection`, `log-injection`, `deserialization`, `expression-injection`, `code-injection`, `csrf`, `weak-randomness`, `weak-crypto`, `hardcoded-*`, `header-injection`.
      - Configuration-only types (rank lower): `cache-controls-missing`, `clickjacking-control-missing`, `autocomplete-missing`, `cookie-flags-missing`, `csp-*`, `session-*`, `*-control-missing`, `*-header-missing`.
      - When the type is unfamiliar, treat as code-sink (safer default — user can override by passing an explicit `vulnID`).
   3. `lastSeenAt` descending
   4. `vulnID` ascending (deterministic tiebreaker)

5. **Persist.** Write `.contrast/findings.json` (see `CONTRACTS.md` for the exact shape). Include the subset of `VulnLight` fields specified in the contract — no more, no less. Downstream skills rely on that shape.

6. **Run verification** (required, below). Write the report to `.contrast/inspect-verification.md`.

7. **Summarize to the user.** See "User-facing communication" below. Plain language: overall counts, a short description of the top finding (title + location if inferable), and a note on whether the top-ranked items are code-sinks or configuration-only. Use titles and file references, not UUIDs. No tier numbers in chat.

## Verification (required)

All assertions record observed values (even passing ones) to provide an audit trail.

### Tier 1 — MCP cross-check (primary, ecosystem-agnostic)

Independence-ish: after writing findings.json, re-issue the **exact same** `search_app_vulnerabilities` call (identical parameters per the Determinism rule) for the **first resolved app** in `.contrast/config.json` — the file's resolution order is deterministic (resolver emits in recon discovery order). No randomness, no seeding. Compare:

- **Check:** set of `vulnID` values returned on the second call equals the set stored for that app in findings.json
- **Expected:** symmetric difference == empty set
- **Record:** observed first-call IDs, observed second-call IDs, diff (truncate if large)

Rationale: catches race conditions, pagination bugs, and stale-cache issues without trusting the agent's interpretation.

### Tier 2 — Filesystem / JSON deltas

- **Check:** `.contrast/findings.json` exists and `mtime > run_start`
- **Check:** `jq '.findings | length'` equals the sum of per-app pagination totals observed
- **Check:** every finding has non-null `vulnID`, `appID`, `severity`, `status`
- **Check:** baseline vs. new counts — report the delta per app, do not treat any specific delta as pass/fail unless explicitly compared to an expected outside signal
- **Record:** observed counts, baseline counts, deltas

### Tier 3 — Recon re-run

Skipped for inspect.

### Tier 4 — Ecosystem-specific

Skipped for inspect.

## Grading rules (strict)

- If MCP cross-check returns a non-empty diff, status is FAIL. Do not attempt to reconcile.
- If `findings.json` shrinks vs. baseline, report it plainly — could be fixes landing, could be loss of data. User decides what it means.
- Do not auto-file issues or mark beads based on findings. Report only.

## Output artifacts

- `.contrast/findings.json` — ranked findings list (see `CONTRACTS.md`)
- `.contrast/inspect-verification.md` — verification report

## User-facing communication

The verification report is the audit trail. The chat is for humans. Plain language; no tier or rubric jargon.

### Narrate these beats

1. Starting — "Pulling current vulnerabilities for [appName]..."
2. Cross-check — "Running the same query twice to make sure Contrast returned stable results." Then: "Confirmed: same N findings both times."
3. Summary — plain-language overview of the top findings. Call out which are code-sinks vs. configuration-only (per Rank step 4).
4. Done — "Findings saved. Full report: `.contrast/inspect-verification.md`."

### Translations (report → chat)

| In the report | In chat |
|---|---|
| "Tier-1 cross-check PASS, symmetric diff empty" | "Checked twice — same answer. Stable." |
| "4 findings, 3 Critical, 1 Note" | "Found 4 vulnerabilities: 3 Critical, 1 Note." |
| "Ranked by severity × code-sink-priority × recency × vulnID" | (say nothing about the sort; just present the ranked list) |
| Listing UUIDs verbatim | Use titles + file:line references. Keep UUIDs to the report unless the user asks. |

When the top finding is a configuration-only vuln (cache controls, clickjacking, autocomplete), say so plainly: "The top-ranked finding is a configuration issue, not a code bug — Critical by severity but there's no sink to patch. Highest-ranked code-level vuln is [type] at [file:line or endpoint]."

## Scripts

None. Inspect is prompt-driven MCP dispatch. The runtime's MCP client does the work.

## Failure modes

- **config.json missing** → invoke `contrast-setup`, then retry. Do not fail outright.
- **All appIds null** → write empty findings.json, verification reports "no resolved apps to inspect", exit success
- **MCP server unreachable** → surface the error to the user verbatim; do not silently return empty
