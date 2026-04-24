# Data Contracts

The three skills share three on-disk artifacts plus a per-skill verification report. These contracts are the coupling surface — skills never call each other's code, only read/write these files.

All artifacts live under `.contrast/` in the scanned workspace.

---

## `.contrast/recon.json` — recon output

Written by `contrast-setup`. Read by `contrast-fix` (for Tier-4 ecosystem dispatch).

**Format:** verbatim output of `contrast-recon` (its `ReconManifest` schema). Carries module discovery results and ecosystem metadata. Passed as stdin to `contrast-resolver` during setup; persisted so downstream skills can reach ecosystem info without re-invoking recon.

**Shape:**
```json
{
  "$schema": "https://contrastsecurity.com/schemas/contrast-recon/v1",
  "version": "1",
  "timestamp": "2026-04-24T09:19:30Z",
  "repository": {
    "url": null,
    "commitSha": null,
    "branch": null,
    "committer": null,
    "runId": null,
    "workflowId": null
  },
  "modules": [
    {
      "name": "smartfix-e2e-test",
      "path": ".",
      "language": "java",
      "buildSystem": "maven",
      "contrastAppName": null,
      "manifests": [{"type": "pom.xml", "path": "./pom.xml"}]
    }
  ]
}
```

**Consumer rules:**
- Look up a module by `path` to find its `language` and `buildSystem` — these drive Tier-4 verification dispatch in `contrast-fix`.
- `modules[]` may be empty if no recognized ecosystems are present in the workspace.
- Never mutate the file; any update is a full re-write by `contrast-setup`.

---

## `.contrast/config.json` — setup output

Written by `contrast-setup`. Read by `contrast-inspect` and `contrast-fix`.

**Format:** verbatim output of `contrast-resolver` (its `ResolverManifest` schema). We do not wrap or transform — downstream skills and external tooling can consume the resolver's native schema.

**Shape:**
```json
{
  "$schema": "https://contrastsecurity.com/schemas/contrast-resolver/v1",
  "version": "1",
  "timestamp": "2026-04-24T09:20:00Z",
  "resolutions": [
    {
      "moduleName": "smartfix-e2e-test",
      "modulePath": ".",
      "appName": "smartfix-e2e-test-java",
      "appId": "550e8400-e29b-41d4-a716-446655440000",
      "confidence": 1.0,
      "method": "DETERMINISTIC",
      "mappingId": null,
      "mappingState": null
    }
  ],
  "summary": {
    "totalCount": 1,
    "resolved": 1,
    "unresolved": 0,
    "mappingsCreated": 0,
    "mappingsExisted": 0
  }
}
```

**Consumer rules:**
- Treat `appId` as the only canonical handle. Use `appName` for display only.
- Iterate `resolutions` where `appId != null`. Preserve unresolved entries for user visibility.
- To find a module's ecosystem (`language`, `buildSystem`), look up the matching `path` in `recon.json`.
- Never mutate the file in place; any update is a full re-write by `contrast-setup`.

---

## `.contrast/findings.json` — inspect output

Written by `contrast-inspect`. Read by `contrast-fix`.

**Shape (skill-defined wrapper around a subset of MCP `VulnLight` fields):**
```json
{
  "$schema": "contrast-skills/findings/v1",
  "timestamp": "2026-04-24T09:35:00Z",
  "appsQueried": [
    {
      "appID": "550e8400-e29b-41d4-a716-446655440000",
      "appName": "smartfix-e2e-test-java",
      "totalFound": 3,
      "queriedAt": "2026-04-24T09:35:01Z"
    }
  ],
  "findings": [
    {
      "vulnID": "1f9a3c2e-4b7d-11ee-be56-0242ac120002",
      "appID": "550e8400-e29b-41d4-a716-446655440000",
      "appName": "smartfix-e2e-test-java",
      "title": "SQL Injection in UserController.userSearch",
      "type": "sql-injection",
      "severity": "CRITICAL",
      "status": "Reported",
      "firstSeenAt": "2026-04-20T14:12:00Z",
      "lastSeenAt": "2026-04-24T09:10:00Z",
      "closedAt": null,
      "environments": ["DEVELOPMENT"],
      "tags": [],
      "sessionMetadata": []
    }
  ]
}
```

**Canonical field set per finding** — no more, no less:
`vulnID`, `appID`, `appName`, `title`, `type`, `severity`, `status`, `firstSeenAt`, `lastSeenAt`, `closedAt`, `environments`, `tags`, `sessionMetadata`.

**Consumer rules:**
- `findings[]` is pre-sorted by rank: severity descending (CRITICAL > HIGH > MEDIUM > LOW > NOTE), then **code-sink priority** (code-level vulnerability types rank above configuration-only types at equal severity), then `lastSeenAt` descending, then `vulnID` ascending. See `contrast-inspect/SKILL.md` for the full code-sink vs configuration-only type lists.
- Use `vulnID` + `appID` as the composite key for all MCP follow-up calls (`get_vulnerability` requires both).
- `appsQueried[]` is audit metadata — shows what the inspect run actually queried, for the verification report.
- `appID` (uppercase `D`) is used throughout `findings.json` — it mirrors the MCP schema. `appId` (lowercase `d`) appears only in `config.json` (resolver schema). Use whichever matches the file you're reading.

---

## `.contrast/<skill>-verification.md` — per-skill verification report

Written by each skill on every run. Human-readable markdown. Machine-auditable — observed values present for every assertion (pass or fail).

**Filename convention:**
- `setup-verification.md`
- `inspect-verification.md`
- `fix-<vulnID>-verification.md`

**Structure:**
```markdown
# <skill> verification

**Run:** 2026-04-24T09:20:00Z
**Workspace:** /path/to/scanned/repo
**Skill version:** 0.1.0
**Overall status:** PASS | FAIL | INCOMPLETE

## Tier 1 — <name> (primary)

| # | Check | Expected | Observed | Status |
|---|---|---|---|---|
| 1 | App smartfix-e2e-test-java exists in MCP | appID == 550e... | appID == 550e... | PASS |

Commands run:
```
search_applications({ name: "smartfix-e2e-test-java" })
# → items[0].appID == "550e8400-e29b-41d4-a716-446655440000"
```

## Tier 2 — Filesystem / JSON

| # | Check | Expected | Observed | Status |
|---|---|---|---|---|
| 1 | config.json mtime > run_start | true | true | PASS |

## Tier 3 / Tier 4

(skipped — not applicable for this skill)
(or: run and reported)

## Summary

- <N> assertions run
- <M> PASS
- <K> FAIL
- Overall: <PASS | FAIL | INCOMPLETE>

## Notes

Free-form: anything the user needs to know. INCOMPLETE reports must list exactly what's required to complete the verification (e.g., "Assess closure requires re-running the instrumented app").
```

**Hard rules for every report:**
1. Include observed values for every assertion — passing ones too. Zero-failure reports must be scrutinizable.
2. INCOMPLETE is a first-class status. Never coerce to PASS when a check could not run.
3. Adversarial framing in the prose: "what could be wrong" not "does this look right".
4. Do not embed raw MCP response bodies, `httpRequest` fields, or captured HTTP traces. Record summarized observations (`vulnID`, `lastSeenAt`, `status`, etc.) — never full payloads. See each SKILL.md's Security section.
5. Do not auto-act on the report (no bug filing, no commits). Human decides.

---

## Chaining rules (shared across all skills)

Skills do not call each other's code. They chain by checking for inputs and instructing the host agent:

- `contrast-inspect` sees no `.contrast/config.json` → instructs agent: "invoke `contrast-setup` first, then resume me"
- `contrast-fix` sees no `.contrast/findings.json` → instructs agent: "invoke `contrast-inspect` first, then resume me"
- `contrast-fix` Tier-4 sees no `.contrast/recon.json` → skip Tier-4 (it's optional).

This is emergent orchestration through the host LLM's skill dispatcher. No plumbing code, no shared state beyond the files above.
