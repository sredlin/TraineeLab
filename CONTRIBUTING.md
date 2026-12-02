# Contributing to TraineeLab

Thank you for helping to improve TraineeLab. This guide covers how to contribute, the project rules, repository layout, build, tests and acceptance. Issues and pull requests are welcome in English or German.

By taking part you agree to the [Code of Conduct](.github/CODE_OF_CONDUCT.md). Please report security problems privately as described in the [security policy](.github/SECURITY.md), not as a public issue.

## Ways to contribute

- **Report a problem** with a deployment or a lab server: [bug report](https://github.com/sredlin/TraineeLab/issues/new?template=bug_report.yml). Check [Troubleshooting](docs/troubleshooting.md) first.
- **Suggest an idea**: [feature request](https://github.com/sredlin/TraineeLab/issues/new?template=feature_request.yml).
- **Improve the documentation** in `docs/` (English).
- **Training content**: lessons and exercises in German and English (planned, see [Training content](#training-content)).
- **Lab data and sample texts** in `scripts/data/<language>` (rules in [scripts/data/README.md](scripts/data/README.md)).
- **Code**: Bicep templates, VM scripts, tests and tools.

## Before you start

- For larger changes, such as a new server, a new parameter or changed behaviour, open an issue first so that we can agree on the approach.
- You do not need an Azure subscription for documentation, lab data, training content or tests. Changes to the templates and VM scripts are tested by the maintainer with test deployments (see [Acceptance](#acceptance)).

## Project rules

- **Generated files** are never edited by hand: `azuredeploy.json`, `scripts/Start-SampleDocuments.ps1`, `scripts/SampleCorpus.*.gz`.
- **VM scripts** in `scripts/` run as Run Command under Windows PowerShell 5.1: compatible with 5.1, ASCII only (transliterate German in comments: ae, oe, ue, ss), and they end with `exit 0`. Helper functions are copied into each script on purpose, because every script is embedded on its own; keep the copies identical.
- **Language of content:** there are no bilingual files. German and English exist only in the lab data (`scripts/data/{de,en}`) and in the training content (`training/{de,en}/`), each language in its own folder; change both languages together there. Documentation (readme, `docs/`, community files) is English. The parameter descriptions in `infra/main.bicep` are English, because they appear in the deployment form of the Azure portal. Code conventions are separate: Pester names (see *Tests* below) and comments in `scripts/` and `infra/` are German, transliterated to ASCII (ae, oe, ue, ss); so are the descriptions inside `infra/modules`.
- **Readme** stays non-technical: no script, parameter or path names, VM sizes or IP addresses. Technical details belong in `docs/`.
- **Public repository:** never write a real DNS zone name (use `lab.example.com` or `<zone>`), subscription or tenant IDs, real e-mail addresses or IP addresses.
- **Fictional data** only from reserved ranges: RFC 2606 domains (`*.example.com`, `.org`, `.net`), German phone numbers for media productions (Bundesnetzagentur), UK drama numbers (Ofcom).
- **No compatibility aliases:** the lab is in development; removed or renamed parameters are not kept as aliases.
- **Tests** must pass on Linux (pwsh 7) and Windows (Windows PowerShell 5.1). Pester `Describe`/`It` names are German, like the existing ones.

## Repository layout

- `infra/`: Bicep (`main.bicep`, `modules/`). `azuredeploy.json` is generated from it and is what the *Deploy to Azure* button loads.
- `scripts/`: VM scripts (Windows PowerShell 5.1), embedded into the template via `loadTextContent`; there are no downloads from the repository at runtime.
- `scripts/data/<language>` (`de`, `en`): lab data, `LabUsers.psd1`, `FileServer.psd1` and the text corpus `corpus`. Both languages have the same structure; the tests check this.
- `tools/`: maintainer tools, such as `Test-LabDeployment.ps1`, `Test-Downloads.ps1`, `Build-SampleArtifacts.ps1`.
- `tests/`: Pester 5, run by the CI (`.github/workflows/validate.yml`).
- `docs/`: lab documentation (English).
- `training/<language>/`: training content (planned).

## Tools and versions

| Tool | Version | Used for |
| --- | --- | --- |
| Azure CLI with Bicep | Bicep v0.40.2, as in the CI (`az bicep install --version v0.40.2`) | building `azuredeploy.json`; another version changes the generator metadata and the CI check fails |
| PowerShell 7 | 7.4 or later | tools and tests |
| Windows PowerShell | 5.1 | VM scripts, generator, tests on Windows |
| Pester | 5.5.0 or later | tests |
| PSScriptAnalyzer | current | static analysis with `PSScriptAnalyzerSettings.psd1` |

## Build the template

`azuredeploy.json` is **generated**; never edit it by hand. Rebuild it after every change to `infra/` or to an embedded script:

```bash
az bicep build --file infra/main.bicep --outfile azuredeploy.json
```

## Lab data and sample documents

The script and texts of the sample documents are kept readable in `scripts/data/<language>/corpus` (rules in [scripts/data/README.md](scripts/data/README.md)), the generator in `scripts/New-SampleDocuments.ps1`. From these, the embedded artefacts `scripts/SampleCorpus.<language>.gz` (VM userData, at most 64 KB Base64 per language) and `scripts/Start-SampleDocuments.ps1` (packed generator) are built. Rebuild them after every change; the tests check that they match:

```powershell
./tools/Build-SampleArtifacts.ps1
```

## Run the generator locally

Try the generator locally (Windows PowerShell 5.1, without Azure):

```powershell
.\scripts\New-SampleDocuments.ps1 -TargetPath C:\Temp\Daten -TargetSizeMB 500 -LabRoot C:\Temp\Lab `
    -CorpusPath .\scripts\data\de\corpus -LabUsersPath .\scripts\data\de\LabUsers.psd1 -ReferenceDate 2026-11-24
```

## Checks

The CI runs the same checks on Linux with pwsh 7 and on Windows PowerShell 5.1. `tests/Haertung.Tests.ps1` covers the error classes found in test deployments: Run Command parameters against the scripts, arguments of scheduled tasks, format strings of the lab info, stderr of native commands under 5.1, time limits, DPAPI. `tests/Docs.Tests.ps1` checks links and anchors in the Markdown files outside `.claude` and in the issue forms, including links to files and templates of this repository, and the language layout: German and English folders only in `scripts/data` and `training`, no language switcher elsewhere, and mirrored training content in `training/de` and `training/en`.

```powershell
'scripts', 'tools' | ForEach-Object { Invoke-ScriptAnalyzer -Path $_ -Recurse -Settings ./PSScriptAnalyzerSettings.psd1 }
Invoke-Pester -Path tests
```

The full suite takes a while under Windows PowerShell 5.1. While working, run single files or filter with `New-PesterConfiguration` (`Filter.FullName`); the CI always runs everything.

## Check downloads

Before every acceptance and after every version change, `./tools/Test-Downloads.ps1` checks all pinned downloads (hash, size) and module versions. If your own network blocks GitHub downloads, run it from a lab VM with `-ResourceGroup <rg> -VmName <vm>`.

## Pull requests

- Changes reach `main` only through a pull request. Merging to `main` is a release: the *Deploy to Azure* button loads `azuredeploy.json` from `main`.
- Create a branch from `main`: `feature/<description>`, `fix/<description>`, `docs/<description>`, `refactor/<description>`, `test/<description>` or `chore/<description>`.
- Write [Conventional Commits](https://www.conventionalcommits.org/) in English: `<type>(<scope>): <description>`, for example `fix(exchange): wait for the transport service before creating connectors`. Keep unrelated changes in separate commits.
- Add an entry to [CHANGELOG.md](CHANGELOG.md) for every change that people who deploy the lab or contribute to it will notice: under the date of the merge, newest first, in *Added*, *Changed*, *Removed* or *Fixed*. Start the entry with **Breaking:** when a parameter is removed, renamed or becomes required, or when behaviour people rely on changes. Changes nobody notices outside the code, such as refactoring tests or CI, need no entry. If the merge happens on a later day, the maintainer moves the entry before merging.
- Choose the pull request template:
  - **Technical changes** (templates, scripts, tests, docs): the default template is filled in automatically.
  - **Training content**: add `?template=training.md` to the URL when opening the pull request, for example `https://github.com/sredlin/TraineeLab/compare/main...<your-branch>?template=training.md` (from a fork: `main...<your-user>:<your-branch>`), or run `gh pr create --template training.md`.
- The CI must be green: *Bicep (Lint, Build, Abgleich)*, *PowerShell (Analyzer, Pester)* and *Windows PowerShell 5.1 (Analyzer, Pester)*. The maintainer merges with a merge commit.

## Training content

Training content lives in `training/<language>/`, one folder per language with the same file names: `README.md` (learning path), `lessons/NN-topic.md` (understand) and `exercises/NN-topic.md` (apply). Lessons explain, exercises let trainees solve realistic tasks in their own lab, with checkable success criteria, staged hints and a model solution. Structure, templates and quality criteria are in [`.claude/skills/training-content/`](.claude/skills/training-content/SKILL.md); the training pull request template lists the checks.

## Acceptance

Changes to `infra/` or `scripts/` are accepted after test deployments by the maintainer: a German and an English lab deployed in parallel (both with second DC, client and file server), without intervention, then `./tools/Test-LabDeployment.ps1 -ResourceGroup <rg> -Wait` with exit code 0 on both.

## Licence

TraineeLab is licensed under the [MIT licence](LICENSE). By contributing, you agree that your contributions are licensed under the same terms.
