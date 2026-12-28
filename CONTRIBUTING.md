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

- For larger changes, such as a new server, a new parameter or changed behaviour, open an issue first so that we can agree on the approach. A new server or component touches many places; see [Extending the lab](#extending-the-lab).
- You do not need an Azure subscription for documentation, lab data, training content or tests. Changes to the templates and VM scripts are tested by the maintainer with test deployments (see [Acceptance](#acceptance)).

## Project rules

- **Generated files** are never edited by hand: `azuredeploy.json`, `scripts/Start-SampleDocuments.ps1`, `scripts/SampleCorpus.*.gz`.
- **VM scripts** in `scripts/` run as Run Command under Windows PowerShell 5.1: compatible with 5.1, ASCII only, and they end with `exit 0`. Helper functions are copied into each script on purpose, because every script is embedded on its own; keep the copies identical.
- **Language of content:** there are no bilingual files. German and English exist only in the lab data (`scripts/data/{de,en}`) and in the training content (`training/{de,en}/`), each language in its own folder; change both languages together there. Documentation (readme, `docs/`, community files) is English. The parameter descriptions in `infra/main.bicep` and the descriptions that Azure shows on resources, such as network security rules and role assignments, are English, because people see them in the Azure portal. Code is English too: comments, log and error messages, Pester names, CI job names, the parameter descriptions inside `infra/modules` and the comments in the lab data files. German in code is content only: the German entries (`de = @{ ... }`) of the language tables in `scripts/`, and the placeholders of the text corpus such as `{Projekt}`, which are still German.
- **Readme** stays non-technical: no script, parameter or path names, VM sizes or IP addresses. Technical details belong in `docs/`.
- **Public repository:** never write a real DNS zone name (use `lab.example.com` or `<zone>`), subscription or tenant IDs, real e-mail addresses or IP addresses.
- **Fictional data** only from reserved ranges: RFC 2606 domains (`*.example.com`, `.org`, `.net`), `.internal` for the AD domain (reserved by ICANN for private networks), German phone numbers for media productions (Bundesnetzagentur), UK drama numbers (Ofcom).
- **No compatibility aliases:** the lab is in development; removed or renamed parameters are not kept as aliases.
- **Tests** must pass on Linux (pwsh 7) and Windows (Windows PowerShell 5.1). Pester `Describe`/`It` names are English, like the existing ones.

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

The *Markdown (markdownlint-cli2)* job checks the style of all Markdown files outside `.claude/`, including the pull request templates. With Node.js and npm installed, run this command from the repository root.

```bash
npx markdownlint-cli2@0.24.2 "**/*.md"
```

The CI runs the PowerShell checks on Linux with pwsh 7 and on Windows PowerShell 5.1. `tests/Hardening.Tests.ps1` covers the error classes found in test deployments: Run Command parameters against the scripts, arguments of scheduled tasks, format strings of the lab info, stderr of native commands under 5.1, time limits, DPAPI. `tests/Docs.Tests.ps1` checks links and anchors in the Markdown files outside `.claude` and in the issue forms, including links to files and templates of this repository, and the language layout: German and English folders only in `scripts/data` and `training`, no language switcher elsewhere, and mirrored training content in `training/de` and `training/en`.

```powershell
'scripts', 'tools' | ForEach-Object { Invoke-ScriptAnalyzer -Path $_ -Recurse -Settings ./PSScriptAnalyzerSettings.psd1 }
Invoke-Pester -Path tests
```

The full suite takes a while under Windows PowerShell 5.1. While working, run single files or filter with `New-PesterConfiguration` (`Filter.FullName`); the CI always runs everything.

## Check downloads

Before every acceptance and after every version change, `./tools/Test-Downloads.ps1` checks all pinned downloads (hash, size) and module versions. If your own network blocks GitHub downloads, run it from a lab VM with `-ResourceGroup <rg> -VmName <vm>`.

## Extending the lab

A new server or component touches several places. Use the file server as the model: `deployFileServer`, `infra/modules/file-server.bicep` and `file-server-join.bicep`, `scripts/Initialize-FileServer.ps1`, `tools/LabChecks/FileServer.ps1`. To find every place that lists the lab VMs, search for the file server (`FS01`, `fs01`, `fileServer`, `file server`).

1. **Parameters** in `infra/main.bicep`: a `deploy<Component>` switch, sizes with `@allowed`, and an English `@description` for each parameter, because the portal form shows them. A component that is on by default is a **Breaking** change in the changelog.
2. **Names and addresses:** VM, computer and, if needed, public IP name in `names` (`vm-<k>-xx01`, `<K>-XX01`, `pip-<k>-xx01`; computer names at most 15 characters), a fixed private IP in `snet-servers`.
3. **Network:** the subnet NSG and the public IPs live in `infra/modules/network.bicep`. Add a public IP only if trainees must reach the VM directly, then put it there with its inbound rule (the private IP as destination, a free priority, the source from a parameter) and pass its ID to the VM module. Never use `*`, `Internet` or `0.0.0.0/0` as a fixed source; the tests only catch `*`.
4. **Bicep module** in `infra/modules/`: Windows Server 2025 and tags. Role assignments for a managed identity get the narrowest scope that works.
5. **Run Commands:** embed each script with `loadTextContent('../../scripts/<Script>.ps1')`; there are no downloads from the repository at runtime. The tests find every Run Command and check that its parameters match the `param()` block of the script and that fixed values match its `ValidateSet`. Time limits and sizes are checked only for the Run Commands the tests list (see step 10): `timeoutInSeconds` must be above the waits inside the script, and Base64 parameters must stay below the Windows command-line limit of 32,767 characters; larger data goes into the VM's `userData`.
6. **Order in `main.bicep`:** set up the VM first. The join module depends on `vnetDns` and runs `Wait-DomainController` before the `JsonADDomainExtension` join, as `file-server-join.bicep` does; further scripts start only after the restart of the join. Add the join module to the `dependsOn` of `labFinalize`, and give the VM an auto-shutdown module that depends on `labFinalize`. Only the first DC never shuts down.
7. **Scripts** in `scripts/`: follow the [project rules](#project-rules) (Windows PowerShell 5.1, ASCII, `exit 0`, identical helper copies such as `Invoke-NativeCommand`), log to `C:\ExchangeLab\Logs`, and pass `LabLanguage` on to scheduled tasks that continue a script after a restart.
8. **Lab data:** data of the fictional company, such as users, groups, shares and sample texts, goes to `scripts/data/de` and `scripts/data/en` with the same structure. Short texts such as those of `Lab-Info.txt` stay in the script as a table for both languages, picked by `LabLanguage`, as in the existing scripts.
9. **Lab info and client:** pass the new computer name to `exchange-install.bicep`, for the lab info on the Exchange server, and, if trainees should reach the server from the client, to `client-join.bicep`, for the lab info and Remote Desktop Manager on the client.
10. **Checks and tests:** a role script `tools/LabChecks/<Role>.ps1` (ASCII, `Write-Check`, `Invoke-Check`) and its target in `tools/Test-LabDeployment.ps1`; pinned downloads of a new script in `tools/Test-Downloads.ps1`. Several tests in `tests/Scripts.Tests.ps1` and `tests/Hardening.Tests.ps1` name the modules and scripts they check: time limits, Base64 sizes, the number of auto-shutdown modules, the order after the join restart, `LabLanguage` forwarding and the arguments of scheduled tasks. Add the new module and script there, and add tests for new rules of the template.
11. **Build:** `az bicep build --file infra/main.bicep --outfile azuredeploy.json`, then the [checks](#checks).
12. **Documentation:** resources, network, sequence, logs, costs and shutdown in `docs/architecture.md`; parameters, quota and duration in `docs/deployment.md`; the region check and the quota table in `docs/trainer.md`; start, stop, costs and the lab check in `docs/operations.md`; known problems in `docs/troubleshooting.md`; the `autoShutdownTime` description in `infra/main.bicep`; the readme only in non-technical words; an entry in `CHANGELOG.md`.
13. **Acceptance:** test deployments in German and English with the new component turned on, as described in [Acceptance](#acceptance).

## Pull requests

- Changes reach `main` only through a pull request. Merging to `main` is a release: the *Deploy to Azure* button loads `azuredeploy.json` from `main`.
- Create a branch from `main`: `feature/<description>`, `fix/<description>`, `docs/<description>`, `refactor/<description>`, `test/<description>` or `chore/<description>`.
- Write [Conventional Commits](https://www.conventionalcommits.org/) in English: `<type>(<scope>): <description>`, for example `fix(exchange): wait for the transport service before creating connectors`. Keep unrelated changes in separate commits.
- Add an entry to [CHANGELOG.md](CHANGELOG.md) for every change that people who deploy the lab or contribute to it will notice: under the date of the merge, newest first, in *Added*, *Changed*, *Removed* or *Fixed*. Start the entry with **Breaking:** when a parameter is removed, renamed or becomes required, when a new component is on by default, or when behaviour people rely on changes. Changes nobody notices outside the code, such as refactoring tests or CI, need no entry. If the merge happens on a later day, the maintainer moves the entry before merging.
- Choose the pull request template:
  - **Technical changes** (templates, scripts, tests, docs): the default template is filled in automatically.
  - **Training content**: add `?template=training.md` to the URL when opening the pull request, for example `https://github.com/sredlin/TraineeLab/compare/main...<your-branch>?template=training.md` (from a fork: `main...<your-user>:<your-branch>`), or run `gh pr create --template training.md`.
- The CI must be green: *Bicep (Lint, Build, Compare)*, *PowerShell (Analyzer, Pester)* and *Windows PowerShell 5.1 (Analyzer, Pester)*. The maintainer merges with a merge commit.

## Training content

Training content lives in `training/<language>/`, one folder per language with the same file names: `README.md` (learning path), `lessons/NN-topic.md` (understand) and `exercises/NN-topic.md` (apply). Lessons explain, exercises let trainees solve realistic tasks in their own lab, with checkable success criteria, staged hints and a model solution. Structure, templates and quality criteria are in [`.claude/skills/training-content/`](.claude/skills/training-content/SKILL.md); the training pull request template lists the checks.

## Acceptance

Changes to `infra/` or `scripts/` are accepted after test deployments by the maintainer: a German and an English lab deployed in parallel (both with second DC, client and file server), without intervention, then `./tools/Test-LabDeployment.ps1 -ResourceGroup <rg> -Wait` with exit code 0 on both.

## Licence

TraineeLab is licensed under the [MIT licence](LICENSE). By contributing, you agree that your contributions are licensed under the same terms.
