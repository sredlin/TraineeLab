---
name: microsoft-lifecycle-check
description: Method for checking TraineeLab against current Microsoft product lifecycles and retirements (Azure API versions, VM sizes, Exchange, Windows, PowerShell modules, Microsoft terminology, procedures in docs, lessons and exercises), with official sources and a fixed finding format. Use for lifecycle audits, "is X still current or supported?" questions and technical checks of content.
---

# Microsoft lifecycle check

Goal: find what in TraineeLab is retired, unsupported, deprecated, outdated or merely superseded, prove it with official sources and report it so the maintainer can decide. Nothing is changed during the check.

## Who runs it

- A single question ("Is module X still current?"): the main session, directly, with 2–3 lookups.
- A full audit, many components or an announcement check: delegate to `traineelab-lifecycle-reviewer`, which has this skill preloaded. Brief it with scope and paths only.

## Ground rules

- No official source, no finding. Without one, report an "Unverified hint", never a retirement or deprecation.
- Never claim a retirement Microsoft has not confirmed. Pick exactly one status from the table below.
- Check what TraineeLab actually uses. Microsoft Graph only if the repo calls it (currently it does not).
- Save tokens: `microsoft_docs_search` first (short excerpts); `microsoft_docs_fetch` or WebFetch only for the one page you need. Stop researching an item once the evidence is clear.

## Where versions and names live

| What | Where |
| --- | --- |
| VM sizes, image SKUs, Exchange ISO URL and hash, client winget packages | parameters in `infra/main.bicep` |
| Resource types and `apiVersion` | `infra/modules/*.bicep` (grep `@20`) |
| Pinned downloads and modules (Posh-ACME, CSS-Exchange, PowerShell 7, WinGet.Client, VC++ redistributables, URL Rewrite, ODT, .NET Desktop Runtime, Remote Desktop Manager, Devolutions.PowerShell) | `scripts/Initialize-ExchangeServer.ps1`, `scripts/Initialize-LabClient.ps1`; `tools/Test-Downloads.ps1` lists what it verifies |
| Required OS builds | grep `26100` in `scripts/` |
| Bicep CLI, CI modules, GitHub Actions versions | `.github/workflows/validate.yml` |
| Product names, procedures, links | `readme.md`, `docs/{de,en}/*.md`, `training/**` |
| Lab facts that content relies on | `scripts/data/{de,en}/LabUsers.psd1`, `scripts/data/{de,en}/FileServer.psd1` |

## Sources, in this order

1. Microsoft Lifecycle: https://learn.microsoft.com/lifecycle/products/
2. Microsoft Learn product docs, e.g. Exchange build numbers (https://learn.microsoft.com/exchange/new-features/build-numbers-and-release-dates), VM size lifecycle (https://learn.microsoft.com/azure/virtual-machines/sizes/lifecycle/retirements-and-capacity-restrictions), "What's new" and deprecation pages.
3. Azure Updates, filtered to retirements: https://azure.microsoft.com/updates
4. Official product team posts on techcommunity.microsoft.com.
5. Community sources only as a pointer, never as the sole proof of a lifecycle or support claim.

Record the publication or update date of every source.

## Status: pick exactly one

| Status | Meaning |
| --- | --- |
| Retired | no longer available or no longer works |
| Unsupported | still works, but no support, fixes or security updates |
| Deprecated | retirement or replacement officially announced; give the date if known |
| Outdated, supported | not current (older CU, older API version), but supported and not announced for retirement |
| Superseded | a newer alternative exists; nothing wrong with the current one |

Azure VM sizes have their own stages (Current, Extended, End of Life, Retired). End of Life means a retirement date is announced: report it as Deprecated. A capacity restriction alone is not a retirement.

## Severity

- **Critical:** a retired or unsupported component is in use, or a security-relevant gap (for example a missing security update).
- **High:** deprecated with a date, or a procedure Microsoft no longer recommends.
- **Medium:** outdated product name, documentation or configuration.
- **Low:** editorial, or superseded only.

## Terminology

- Reference: [terminology.md](terminology.md). Add an entry only with an official source and the review date.
- Check the context before flagging. Historical statements and migration guides may use old names (name old and new together). Product IDs, cmdlets, URLs and virtual directories keep their names: `/ecp`, `/owa`, `O365ProPlusRetail`, `BlockAADWorkplaceJoin`.
- Never mass-replace. Never treat different products as one: Active Directory is not Microsoft Entra ID; Microsoft Entra Connect Sync is not Microsoft Entra Cloud Sync.
- Give the exact replacement for German and English texts.

## Finding format

```markdown
### [Severity] Short title
- Status: one of the five
- Location: path:line (several allowed)
- Current: version or wording in the repo
- Problem: what is wrong
- Reason: technical justification
- Source: URL, title, published or updated date
- Support / retirement date: date, or "none announced"
- Impact on TraineeLab: what breaks or misleads, for whom
- Recommendation: concrete next step
```

## Report layout

1. Header: date, scope, what was checked.
2. Summary table: severity, title, location.
3. Findings, ordered by severity.
4. Unverified hints, each with what would be needed to verify it.
5. Checked without findings: one line per area, so the coverage is visible.
