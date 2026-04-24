---
name: contrast-fix
description: Propose an in-place patch for a Contrast vulnerability and verify closure via the Contrast platform. Requires .contrast/findings.json — if missing, invoke contrast-inspect first. Use when the user asks to fix a specific vulnerability, "fix the top vuln", "fix the critical SQLi", or similar.
---

# contrast-fix

Loads a ranked finding from `.contrast/findings.json`, retrieves its full stack trace and remediation hint via MCP, proposes an in-place patch in the editor, and verifies closure by re-querying the platform for the specific `vulnID`.

## When to run

- User asks to fix a vulnerability — by `vulnID`, by severity ("fix the top critical"), or the top-ranked one by default
- User is triaging and wants to propose + evaluate a fix before committing

## Preconditions

- `.contrast/findings.json` exists with at least one finding. If missing, **invoke `contrast-inspect` first, then retry** — do not fail.
- The workspace contains the source files referenced in the target vuln's stack trace. If not, surface clearly and stop.

## Determinism (mandatory)

MCP tool parameters in this skill are **canonical, not illustrative**. Call the tools with exactly the arguments written below — do not add, remove, or adjust filters based on your own judgment. Two runs against the same workspace and the same Contrast state must produce identical reports (barring `patch_apply_time`, which is intentionally wall-clock). If a parameter needs to change, update this SKILL.md first, not the call at runtime.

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

MCP tools return payloads that can contain cookies, bearer tokens, session identifiers, internal URLs, user identifiers, and captured HTTP request/response traces (notably the `httpRequest` field on vulnerabilities). These are NOT Contrast credentials — they're your application's sensitive data, often equally critical. **This skill is especially exposed to this risk** because it calls `get_vulnerability`, which returns full stack traces and attack-vector payloads.

- **Never paste `httpRequest` or full HTTP trace fields verbatim** into chat, logs, or verification reports.
- **Summarize, don't dump.** For a captured request, record method + path + a redaction marker (e.g., `GET /api/user-search?name=<redacted>`). Drop headers entirely unless the user explicitly asks.
- **Never embed raw MCP response bodies** in verification reports. Record the specific fields you asserted on (`vulnID`, `lastSeenAt`, `status`) — not the full response.
- **Stack trace frames are generally safe to record** (file paths, line numbers, class names). Strip any frame that contains user data.
- When in doubt, redact. The verification report is an audit trail, not a debug dump.

These rules apply equally across chat, `.contrast/*.md` reports, commit messages, and any file inside the workspace.

## Steps

1. **Select the target vuln.**
   - If the user passed a `vulnID`, use it.
   - Otherwise read `.contrast/findings.json` and pick the top-ranked finding. Findings are pre-sorted by: severity → code-sink priority → `lastSeenAt` descending → `vulnID` ascending (the full ranking spec lives in inspect's SKILL.md).
   - Record `target_vuln_id`, `target_app_id`, `target_severity`, `target_type`.

2. **Fetch full detail.** Call `get_vulnerability({ vulnId: <target>, appId: <target> })`. Extract the fields needed for patch reasoning only:
   - `stackTrace[]` — the sink file and line
   - `howToFix` — remediation hint
   - `hint` — type-specific context

   Do NOT extract `httpRequest`, `httpResponse`, or any captured HTTP traces unless the user explicitly asks — those fields often contain application-level secrets (cookies, tokens, user data). See the Security section above.

3. **Locate the sink.** From the top frame of `stackTrace[]`, resolve the sink's absolute file path and line. Read surrounding context (~20 lines) to understand the code shape.

4. **Capture pre-fix baseline.** Before writing any code:
   - Re-call `search_app_vulnerabilities({ appId: target_app_id, statuses: "Reported,Suspicious,Confirmed" })`
   - Verify `target_vuln_id` appears in the response — record `baseline_present: true`. If absent, the vuln is already closed; stop and tell the user.
   - Record the full list of active `vulnID`s — this is the baseline for delta assertion.

5. **Propose the patch.** In the editor, edit the sink file to apply the remediation. Keep the change minimal and scoped to the sink. Do not refactor surrounding code. Do not add tests. Do not touch unrelated files.

6. **Run verification** (see below). Write the report to `.contrast/fix-<target_vuln_id>-verification.md`.

7. **Summarize to the user.** See "User-facing communication" below. Plain language, short. Lead with what changed, whether Contrast confirmed closure (PASS / INCOMPLETE / FAIL), and what to do next. No tier numbers or rubric jargon in chat.

## Verification (required — this is where the skill earns its keep)

The fix skill's verification is the core value proposition. Do not weaken it.

### Tier 1 — Contrast platform confirms closure (primary)

**This is the binary signal. Everything else is secondary.**

- **Pre-patch baseline:** call with **exactly** these parameters (matches inspect's call so results are directly comparable):
  ```
  search_app_vulnerabilities({
    appId: target_app_id,
    pageSize: 100,
    severities: "CRITICAL,HIGH,MEDIUM,LOW,NOTE",
    statuses: "Reported,Suspicious,Confirmed"
  })
  ```
  Paginate until `hasMorePages == false`. Confirm `target_vuln_id` is present in the collected items. Record its `lastSeenAt` value as `baseline_last_seen`. Record `patch_apply_time` the moment before the edit lands (ISO-8601).
- **Post-patch closure (channel-aware):**
  - **Assess channel (runtime-instrumented app):** after the patch, the instrumented app must be rebuilt, restarted, and the patched code path re-exercised. The Contrast agent batches telemetry; the platform reflects the fix only after new session data arrives without the vuln. Poll-with-timeout:
    - retry `search_app_vulnerabilities` every 5 seconds, up to 60 seconds
    - PASS condition: `target_vuln_id` is absent from active-statuses results, OR its `lastSeenAt` remains ≤ `patch_apply_time` after re-exercising the sink (i.e. no new detection since the fix)
    - FAIL condition: `lastSeenAt > patch_apply_time` (the agent detected the vuln again post-patch — fix did not land)
    - INCOMPLETE condition: timeout expired without a conclusive state change. Report exactly what's needed: "re-exercise the patched endpoint and retry."
  - **Scan channel (SAST):** if `get_scan_project({ projectName: <appName> })` returns a project, a fresh scan reflects static fixes without runtime. Require `lastScanTime > patch_apply_time` before checking closure. If the latest scan predates the patch, mark INCOMPLETE with "re-scan required."
- **Never fixed-sleep.** Always poll-with-timeout.
- **Record for both baseline and closure:** observed `lastSeenAt`, observed `status`, the vulnID set (summarized — IDs only, no metadata dumps), `patch_apply_time`, the channel used, poll iteration count. Do NOT embed raw MCP response bodies — they can contain `httpRequest` captures and other sensitive fields (see Security section above).

### Tier 2 — Filesystem / diff assertions (ecosystem-agnostic)

- **Check:** `git diff` (or equivalent) is non-empty
- **Check:** the diff touches exactly the file reported in the vuln's top stack-trace frame
- **Check:** the diff overlaps the line range reported in that frame (±5 lines tolerance)
- **Check:** no files outside the expected sink were modified
- **Record:** observed touched files, observed overlap, hunk excerpt

### Tier 3 — Recon re-run

Skipped for fix.

### Tier 4 — Ecosystem-specific build/test (last resort, optional)

Dispatched from ecosystem metadata in `.contrast/recon.json` (each module entry carries `language` and `buildSystem`). Find the recon module whose `path` matches the sink's location, then dispatch:

- `java` + `maven` → `mvn -q -pl <module> compile` exit 0
- `java` + `gradle` → `./gradlew :<module>:compileJava`
- `node` + `npm` → `npm run build` if a build script exists
- `python` → `python -c "import ast; ast.parse(open('<sink>').read())"` (syntactic sanity only)
- `go` → `go build ./<module>/...`

If `recon.json` doesn't cover the sink's module or lacks `language`/`buildSystem`, skip Tier 4 and note it in the report. **Never required for a pass.**

## Grading rules (strict)

- **Tier 1 closure check is mandatory for a PASS.** If it is not possible in this environment (e.g., Assess channel without a re-run), the report is marked INCOMPLETE, not PASS. Tell the user what's needed to complete the check.
- Never explain away a Tier 1 failure. If the vuln ID is still in active statuses, the fix did not land — revert or iterate.
- Do not commit, push, or open a PR automatically. Human decides based on the verification report.
- Treat green reports with suspicion. Verify the checks actually ran (observed values present, not elided).

## Output artifacts

- Edited source file(s) — the patch itself, uncommitted
- `.contrast/fix-<target_vuln_id>-verification.md` — verification report

## User-facing communication

The verification report (`.contrast/fix-<vulnID>-verification.md`) is the audit record — rigorous. The chat is for humans. Plain language; no tier/rubric jargon.

### Narrate in this order

1. **Target** — "Fixing the [type] in [file:line] (vulnID [short])."
2. **Baseline** — "Confirmed with Contrast that this vuln is currently reported."
3. **Change** — one-line plain diff summary: "Replaced string-concat SQL with PreparedStatement + bind parameters."
4. **Build sanity** — "Compiles cleanly." (only if Tier-4 ran)
5. **Closure** — the important line: PASS / INCOMPLETE / FAIL with a plain-language reason.
6. **Next step** — concrete commands if INCOMPLETE; "your call on commit" if PASS; "re-check for secondary sinks" if FAIL.
7. **Safety** — "I didn't commit, push, or revert anything."

### INCOMPLETE is not a failure — narrate it right

INCOMPLETE means "I couldn't prove the fix worked, not that it didn't." Lead with what WAS done right (patch applied, compiles), then explain what's missing as a concrete next step.

**Bad (rubric-speak):**
> "Tier-1 closure check INCOMPLETE: lastSeenAt predates patch_apply_time but the instrumented app has not been rebuilt/restarted/re-exercised since the patch."

**Good (human):**
> "The patch is applied and compiles cleanly. But Contrast can't confirm closure yet — the instrumented app hasn't run against the patched code, so the platform hasn't had a chance to re-observe the endpoint. To finish verifying: rebuild, restart the agent-attached jar, curl the endpoint, then re-run inspect. Exact commands are in the verification report."

### Translations (report → chat)

| In the report | In chat |
|---|---|
| "patch_apply_time = 2026-04-24T14:05:27Z" | "Applied the fix at 14:05 UTC." |
| "Tier-1 closure poll, iteration 2, stable" | "Checked with Contrast twice over 10 seconds — same state." |
| "vulnID still in active statuses, lastSeenAt ≤ patch_apply_time" | "Contrast still lists this vuln, but hasn't re-detected it since before the patch." |
| "Tier-4 build check PASS (mvn compile exit 0)" | "Build still compiles." |
| "9 assertions: 8 PASS, 0 FAIL, 1 INCOMPLETE" | (say nothing about counts — lead with the overall verdict) |

### Final summary template

Short, plain, readable. Adapt to the actual run:

> Done.
>
> **Changed:** `<file>:<line>` — <one-sentence diff>.
> **Compiles:** ✓ (if checked)
>
> **Closure:** [PASS | INCOMPLETE | FAIL]
> <one-line plain-language explanation>
>
> [if INCOMPLETE] **To finish verifying:**
> 1. <command>
> 2. <command>
>
> I didn't commit, push, or revert anything.
> Full report: `.contrast/fix-<vulnID>-verification.md`.

## Scripts

None. Fix is prompt-driven: file reads, code edits, MCP calls. No bespoke tooling.

## Failure modes

- **findings.json missing** → invoke `contrast-inspect`, retry
- **Sink file missing from workspace** → stop, report, do not patch anything
- **Patch compiles but vuln still present** → Tier 1 fails, report INCOMPLETE or FAIL, suggest re-reading stack trace for secondary sinks
- **User's patch idea is off-target** → propose, let user accept or reject before applying
