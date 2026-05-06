# Contrast Skills

Portable Agent Skills that collapse Contrast Security vulnerability remediation into three commands:

| Skill | Purpose | Typical invocation |
|---|---|---|
| `contrast-setup` | Discover this repo's modules and map them to Contrast application IDs | "set up Contrast for this repo" |
| `contrast-inspect` | Pull the current vulnerabilities for mapped apps | "list the vulnerabilities" |
| `contrast-fix` | Propose a patch for a vulnerability and verify closure via the Contrast platform | "fix the top critical" |

Built on the open [Agent Skills spec](https://agentskills.io). Runs in any compliant runtime. A `.claude-plugin/plugin.json` is included for Claude Code drop-in.

### Tested with

| Runtime | Model | Status |
|---|---|---|
| Claude Code | Opus 4.7 (1M context) | ✓ pass |
| Claude Code | Sonnet 4.6 (1M context) | ✓ pass |
| Codex CLI | gpt-5.4 | ✓ pass |
| Gemini CLI | gemini-3-flash-preview | ✓ pass |

Three agent families, two Claude tiers, equivalent output. Determinism + ranking + verification + credential handling rules all hold cross-runtime.

## ⚠️ Data privacy

These skills surface Contrast vulnerability data — code paths, stack traces, remediation hints — to whichever AI runtime you run them in. That data is sensitive. **Only use with AI services that contractually prohibit model training on your inputs.**

- **Unsafe:** public consumer LLM products that train on prompts.
- **Potentially safe:** enterprise services with contractual privacy guarantees (AWS Bedrock, Azure OpenAI, Google Cloud AI, Anthropic enterprise plans).
- Consult your security team before running against a production Contrast org.

Same warning applies as [mcp-contrast's README](https://github.com/Contrast-Security-OSS/mcp-contrast#-critical-security-warning).

## Install mcp-contrast first

`contrast-inspect` and `contrast-fix` dispatch MCP tool calls to the [`mcp-contrast`](https://github.com/Contrast-Security-OSS/mcp-contrast) server. Install and configure it in your runtime **before** running these skills — otherwise 2 of 3 skills fail at the first tool call.

Install guides (pick your runtime):
- [Claude Code](https://github.com/Contrast-Security-OSS/mcp-contrast/blob/main/docs/installation-guides/install-claude-code.md)
- [Claude Desktop](https://github.com/Contrast-Security-OSS/mcp-contrast/blob/main/docs/installation-guides/install-claude-desktop.md)
- [VS Code (Copilot)](https://github.com/Contrast-Security-OSS/mcp-contrast/blob/main/docs/installation-guides/install-vscode.md)
- [IntelliJ](https://github.com/Contrast-Security-OSS/mcp-contrast/blob/main/docs/installation-guides/install-intellij.md)
- [Cline](https://github.com/Contrast-Security-OSS/mcp-contrast/blob/main/docs/installation-guides/install-cline.md)
- Any other MCP host: see the [docs directory](https://github.com/Contrast-Security-OSS/mcp-contrast/tree/main/docs/installation-guides)

**Pin the Docker tag.** Pick a specific version from [mcp-contrast releases](https://github.com/Contrast-Security-OSS/mcp-contrast/releases), not `:latest`. Supply-chain hygiene.

**Configure all credentials in the MCP server's env block.** mcp-contrast needs `CONTRAST_HOST_NAME`, `CONTRAST_API_KEY`, `CONTRAST_SERVICE_KEY`, `CONTRAST_USERNAME`, `CONTRAST_ORG_ID`. Without these the tool calls return auth errors. See the full env reference in [Requirements](#requirements) below.

Verify mcp-contrast is installed by invoking any tool — e.g., ask your runtime to "search Contrast applications." If tools are exposed and the call succeeds, you're ready.

## Install

```bash
git clone https://github.com/Contrast-Security-OSS/contrast-security-mcp-skills
```

That's it — no build step, no package manager. The skills are markdown files read directly by the agent runtime.

## Quick start (Claude Code)

```bash
claude --plugin-dir /path/to/contrast-security-mcp-skills   # replace with your clone path
```

Then, inside a Contrast-instrumented repository, describe your goal — the skills activate from their descriptions:

- "set up Contrast here" → invokes `contrast-setup`
- "list vulnerabilities for this repo" → invokes `contrast-inspect`
- "fix the top SQL injection" → invokes `contrast-fix`

**Each skill self-heals.** If you invoke `contrast-fix` in a cold workspace (no config, no findings), the agent chains setup → inspect → fix in order. No flags, no orchestration.

## Other runtimes

Each `skills/<name>/` directory is a standalone, spec-compliant Agent Skill. Drop them into your runtime's discovery path:

- Cursor: `.cursor/skills/<name>/`
- Codex: per its skill-loading convention
- Gemini CLI: per its skill-loading convention
- Generic / agent-agnostic: `~/.agents/skills/<name>/` or `<project>/.agents/skills/<name>/`

The Claude Code plugin wrapper is purely additive — removing it does not affect skill portability.

## Requirements

| Requirement | Why |
|---|---|
| Docker running | `contrast-setup` wraps `contrast/contrast-recon:v1.0.26` |
| `mcp-contrast` installed and configured in your runtime | `contrast-inspect` and `contrast-fix` dispatch MCP tool calls. See [Install mcp-contrast first](#install-mcp-contrast-first) above. |
| Contrast credentials exported in your shell | Required by the Docker pipeline and by mcp-contrast |
| `python3` on `PATH` | `contrast-setup`'s `run.sh` uses `python3` to parse the resolver summary line |

**Env vars** — copy [`.env.example`](./.env.example) to `.env`, fill in, then `source .env`:

| Variable | Used by | Notes |
|---|---|---|
| `CONTRAST_HOST_NAME` | setup, mcp-contrast | e.g. `app.contrastsecurity.com` |
| `CONTRAST_API_KEY` | setup, mcp-contrast | API key |
| `CONTRAST_AUTH_TOKEN` | setup (resolver) | base64 of `username:service_key` |
| `CONTRAST_ORG_ID` | setup, mcp-contrast | organization UUID |
| `CONTRAST_USERNAME` | mcp-contrast | your Contrast username |
| `CONTRAST_SERVICE_KEY` | mcp-contrast | your Contrast service key |

Docker image is pinned for supply-chain safety. Never `:latest`.

## Example run

```text
You:     Fix the top critical vulnerability.

Claude:  I don't see .contrast/config.json — running contrast-setup first.
         [docker recon | resolver pipeline runs, ~5s]
         setup: 1 modules, 1 resolved, 0 unresolved → .contrast/config.json

         Running contrast-inspect to pull current findings.
         [MCP: search_app_vulnerabilities, ranked by severity → code-sink priority → recency]
         3 findings, top is CRITICAL sql-injection in UserController.

         Running contrast-fix on vulnID 1f9a3c2e…
         [MCP: get_vulnerability → stack trace → sink at UserController.java:36]
         Baseline captured: vuln present, lastSeenAt 2026-04-24T09:10:00Z.
         Proposing patch: replace string concatenation with PreparedStatement.

         [patch applied]
         patch_time = 2026-04-24T09:40:12Z
         Rebuild + restart the instrumented app, then re-exercise the endpoint.
         [poll search_app_vulnerabilities every 5s up to 60s]

         CLOSURE PASS: target vulnID no longer in active statuses.
         Verification report: .contrast/fix-1f9a3c2e-…-verification.md
```

## Verification reports

Every skill produces a markdown report at `.contrast/<skill>-verification.md` (or `.contrast/fix-<vulnID>-verification.md`). Every row has **observed values** — not just failures. Every skill has explicit **adversarial grading rules**:

- No rationalization. Failures are never explained away.
- Evidence-first. A zero-failure report without observed values is void.
- **INCOMPLETE is not PASS.** If the environment couldn't prove closure (e.g., the instrumented app wasn't re-exercised), the skill says INCOMPLETE. It never fakes success.

This matters because LLMs cannot reliably self-correct without external feedback (Huang et al., ICLR 2024). Verification in these skills is always grounded in executable, platform-observed signals — never "does this look right?"

## Troubleshooting

| Symptom | Likely cause | Fix |
|---|---|---|
| `docker: command not found` / daemon errors in setup | Docker not running | Start Docker Desktop |
| `setup: 1 modules, 0 resolved, 1 unresolved` | Module name doesn't match any Contrast app | Add `contrastAppName:` to your `contrast_security.yaml`, or create the app in Contrast first |
| `contrast-inspect` reports 0 findings but you expect some | The app hasn't reported vulns yet (Assess requires a recent session) | Start the instrumented app, exercise vulnerable endpoints, retry |
| `contrast-fix` closure poll returns INCOMPLETE | Agent telemetry hasn't flushed after patch | Re-exercise the patched endpoint, wait the poll interval. Telemetry batching can take up to 60s |
| `CONTRAST_HOST_NAME: export this env var before running` (script exits immediately) | Credentials not exported in the shell. The setup script fails fast — it does not source an env file on your behalf. | `source .env` in the shell before running the skill (or before `claude --plugin-dir …`). See `.env.example`. |

## Contracts (for contributors)

Shapes of all on-disk artifacts — `.contrast/recon.json`, `.contrast/config.json`, `.contrast/findings.json`, `.contrast/*-verification.md` — live in [`CONTRACTS.md`](./CONTRACTS.md). The three skills couple through these files only. Adding a fourth skill means reading one of these contracts and writing its own.

## License

Apache 2.0 — see [LICENSE](./LICENSE).

## Acknowledgments

Built on top of work shipped by the aiml-team: `contrast-recon`, `contrast-resolver`, and `mcp-contrast`. Nothing new invented; everything composed.
