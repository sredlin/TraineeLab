## Summary

<!-- What changes and why? Link the issue, for example "Closes #12". Training content? Use the training template instead: add ?template=training.md to the URL. -->

## Type of change

- [ ] Bug fix
- [ ] New feature or parameter
- [ ] Documentation
- [ ] Lab data or sample texts
- [ ] Tests, CI or tooling

## Checklist

- [ ] PSScriptAnalyzer and Pester pass locally (commands in [Checks](https://github.com/sredlin/TraineeLab/blob/main/CONTRIBUTING.md#checks)).
- [ ] `azuredeploy.json` rebuilt after changes to `infra/` or embedded scripts; `./tools/Build-SampleArtifacts.ps1` run after changes to the corpus or the generator.
- [ ] VM scripts are Windows PowerShell 5.1 compatible, ASCII only, end with `exit 0`; copied helper functions are identical.
- [ ] Documentation in `docs/` updated; the readme stays non-technical.
- [ ] `CHANGELOG.md` entry added for noticeable changes, with **Breaking:** where deployment input or behaviour changes.
- [ ] Lab data changed in both languages (`scripts/data/de` and `scripts/data/en`), if affected.
- [ ] Only fictional data from reserved ranges; no secrets, real zone names, IP addresses or IDs.

## Test deployment

- [ ] Not needed (no change to `infra/` or `scripts/`)
- [ ] Done: <!-- languages, optional components, result of Test-LabDeployment.ps1 -->
- [ ] Please run it (maintainer)
