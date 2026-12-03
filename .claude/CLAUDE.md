# TraineeLab

One-click Azure lab of a fictional company: AD DS, Exchange Server SE, file server and a Windows 11 client. Public GitHub repository, one maintainer. Documentation is in English; the lab data and the training content exist in German and English.

## Layout

- `infra/`: Bicep (`main.bicep`, `modules/`). `azuredeploy.json` is generated from it.
- `scripts/`: VM scripts (Windows PowerShell 5.1), embedded into the template via `loadTextContent`. Lab data per language in `scripts/data/{de,en}`.
- `tools/`: maintainer tools such as `Test-LabDeployment.ps1`, `Test-Downloads.ps1`, `Build-SampleArtifacts.ps1`.
- `tests/`: Pester 5. CI (`.github/workflows/validate.yml`) runs them on pwsh 7 (Linux) and Windows PowerShell 5.1.
- `docs/`: lab documentation, English only. `readme.md` is English only.
- `training/{de,en}/` with `README.md` (learning path), `lessons/`, `exercises/`: training content, one folder per language (planned; see skill `training-content`).

## Commands

```powershell
az bicep build --file infra/main.bicep --outfile azuredeploy.json   # after changes to infra/ or embedded scripts
./tools/Build-SampleArtifacts.ps1                                   # after changes to the sample corpus or generator
'scripts', 'tools' | ForEach-Object { Invoke-ScriptAnalyzer -Path $_ -Recurse -Settings ./PSScriptAnalyzerSettings.psd1 }
Invoke-Pester -Path tests
```

## Always

- Never edit generated files by hand: `azuredeploy.json`, `scripts/Start-SampleDocuments.ps1`, `scripts/SampleCorpus.*.gz`.
- `scripts/`: Windows PowerShell 5.1 compatible, ASCII only, end with `exit 0`. Helper functions are copied into each script on purpose because every script is embedded standalone; keep the copies identical.
- Tests must pass on Linux and Windows. Pester `Describe`/`It` names are English, like the existing ones.
- Language of content: no bilingual files. German and English exist only in `scripts/data/{de,en}` and `training/{de,en}/`, each language in its own folder; change both languages together there. Documentation (readme, `docs/`, community files), the parameter descriptions in `infra/main.bicep` (the portal form) and the descriptions Azure shows on resources (NSG rules, role assignments) are English. Code is English too: comments, log and error messages, Pester names, CI job names, the parameter descriptions inside `infra/modules` and the comments in the lab data files. German in code is content only: the `de` entries of the language tables in `scripts/` and the corpus placeholders such as `{Projekt}` (still German). The readme stays non-technical: no script, parameter or path names, VM sizes or IP addresses.
- Public repository: never write the real parent DNS zone name (use `lab.example.com` or `<zone>`), subscription or tenant IDs, real e-mail or IP addresses.
- Fictional data only from reserved ranges: RFC 2606 domains, `.internal` for the AD domain (ICANN), Bundesnetzagentur drama numbers (DE), Ofcom drama numbers (UK).
- The lab is in development: removed or renamed parameters get no compatibility aliases.
- `CHANGELOG.md`: every change that people who deploy or contribute will notice gets an entry under its merge date (Added, Changed, Removed, Fixed; **Breaking:** for removed, renamed or newly required parameters, new components on by default and changed behaviour). Refactoring of tests or CI alone needs none. Right before `gh pr merge`, check that the date heading is today's date and move the entry if not.
- Conventional Commits in English. Default branch is `main`; merging to `main` is a release, because the Deploy to Azure button loads `azuredeploy.json` from `main`.
- Changes reach `main` only through a pull request with green CI, merged with `gh pr merge --merge` (a ruleset enforces this). For this repository this replaces the local merge through a temporary worktree; pushing the branch, opening and merging the pull request still need the maintainer's explicit approval.

## Agents and skills

The main session decides when to delegate. Do small tasks yourself, with a skill if one fits: a single question, one finding, a typo, a code change together with its docs.

- `traineelab-lifecycle-reviewer` (read-only): full lifecycle audits, impact of a Microsoft announcement, technical check of claims the training designer listed for review.
- `traineelab-training-designer`: new or revised chapters under `training/` (lessons and exercises, German and English) once goals are agreed with the maintainer; didactic reviews.
- Skills: `microsoft-lifecycle-check` (method, sources, finding format), `training-content` (structure, templates, quality criteria).
- Briefing an agent: goal, paths, limits, expected output. Name files instead of pasting them. One agent at a time, never in parallel.
- Before merging to `main`: run `/code-review`; for changes in `infra/` or `scripts/` also `/security-review`.
