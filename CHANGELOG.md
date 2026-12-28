# Changelog

Notable changes to TraineeLab. The lab has no releases: the *Deploy to Azure* button always deploys the current state of `main`, so changes are listed by the date they reached `main`, newest first.

**Breaking** marks a change that needs different input when you deploy, or that changes behaviour you may rely on. The lab is in development: removed or renamed parameters get no aliases, so check this list before you deploy with saved parameters.

The history starts with the rebuild on 2026-11-22. The earlier Exchange 2016 lab (2019 to 2023) is not covered.

## 2026-12-28

### Added

- Every pull request now checks Markdown style with `markdownlint-cli2`. See [Checks](CONTRIBUTING.md#checks) to run it locally.

## 2026-12-03

### Changed

- **Breaking:** the template checks three inputs before it creates anything: `trainee` must be three letters a-z, `allowedRdpSourcePrefix` must not be `*`, `Any`, `Internet` or a prefix ending in `/0`, and `autoShutdownTime` must be a time in `HHmm` format. A wrong value stops the deployment during validation with a message that names the parameter ([#17](https://github.com/sredlin/TraineeLab/pull/17)).
- The descriptions that Azure shows on the network security rules and role assignments are in English ([#17](https://github.com/sredlin/TraineeLab/pull/17)).
- **Breaking:** the AD domain is `<k>.internal` instead of `<k>.intern`. ICANN reserved `.internal` for private networks in 2024, `.intern` is not reserved. Labs deployed before keep `<k>.intern`; redeploying one with the current template stops at the domain controller with a message. Delete the lab's resources first, then deploy again ([#18](https://github.com/sredlin/TraineeLab/pull/18)).
- **Breaking:** the lab scripts log in English. Warnings and errors in `C:\ExchangeLab\Logs` start with `WARNING:` and `ERROR:` instead of `WARNUNG:` and `FEHLER:`, and the `State` of the sample documents in `C:\ExchangeLab\sample-documents.json` is `running`, `continuing` or `done`. Searches or scripts that look for the German words need the English ones. Lab-Info on the desktop stays in the lab language ([#19](https://github.com/sredlin/TraineeLab/pull/19)).
- Code, tests and CI are in English: comments and messages of the scripts and tools, the comments in the lab data files and in Bicep, the Pester test names (`tests/Haertung.Tests.ps1` is now `tests/Hardening.Tests.ps1`) and the CI job *Bicep (Lint, Build, Compare)*. The lab data and the training content stay in German and English ([#19](https://github.com/sredlin/TraineeLab/pull/19)).

### Fixed

- The lab check reports failed runs of the daily maintenance on the Exchange server. Their log line did not start with the error marker, so the check of the logs missed them ([#19](https://github.com/sredlin/TraineeLab/pull/19)).

## 2026-12-02

### Added

- Security policy with private vulnerability reporting, contributing guide, code of conduct, issue forms and pull request templates for technical changes and training content ([#7](https://github.com/sredlin/TraineeLab/pull/7)).
- Checks of the documentation in every pull request: links, anchors and language layout ([#8](https://github.com/sredlin/TraineeLab/pull/8)). Dependabot proposes updates of the GitHub Actions once a month.
- This changelog.
- Claude Code configuration for maintainers: a lifecycle reviewer and a training designer with their skills; the training content criteria live there.
- Trainer guide: prepare labs for a group of trainees (parent DNS zone with delete lock and CAA, resource providers, region, vCPU and public IP quota, roles and their reach, demo tenants, costs), check all labs and orphaned delegations, and remove them at the end ([#10](https://github.com/sredlin/TraineeLab/pull/10)).
- Checklist for contributors who add a server or component to the lab, in the contributing guide ([#12](https://github.com/sredlin/TraineeLab/pull/12)).

### Changed

- The documentation is English only: `docs/en/` moved to `docs/`, the development guide became `CONTRIBUTING.md`, and the rules for the text corpus are in English ([#7](https://github.com/sredlin/TraineeLab/pull/7)). German and English remain in the lab data (`labLanguage`) and, in the future, in the training content under `training/de` and `training/en`.
- Changes reach `main` only through pull requests with green CI ([#7](https://github.com/sredlin/TraineeLab/pull/7)).
- The deployment form in the Azure portal is in English: all parameter descriptions and the template's name and description ([#11](https://github.com/sredlin/TraineeLab/pull/11)).

### Removed

- **Breaking:** the German documentation `docs/de/` and the German part of the readme. Links to `docs/de/…` or `docs/en/…` no longer work; use `docs/…` ([#7](https://github.com/sredlin/TraineeLab/pull/7)).

### Fixed

- The architecture documentation states the Let's Encrypt limits correctly: 50 new certificates per registered domain and 5 per lab within 7 days ([#10](https://github.com/sredlin/TraineeLab/pull/10)).

## 2026-11-30

### Changed

- **Breaking:** auto-shutdown is mandatory and can no longer be turned off. `autoShutdownTime` (default `1900`) no longer accepts an empty value. The new parameter `autoShutdownTimeZone` (default `W. Europe Standard Time`) selects the time zone. The schedules apply to Exchange, the second domain controller, the client and the file server; the first domain controller is never deallocated. They are created only at the end of the deployment, so a deployment that starts late is not shut down halfway through.
- **Breaking:** the default branch is `main` instead of `master`. The *Deploy to Azure* button and the CI use `main`; links to `master` no longer work ([#6](https://github.com/sredlin/TraineeLab/pull/6)).

## 2026-11-27

### Added

- Client: winget packages installed for all users (`clientWingetPackages`, default Visual Studio Code) and kept up to date by a scheduled task; OWA and ECP entries in Remote Desktop Manager.
- Tools for checking a lab: `tools/Test-LabDeployment.ps1` checks a finished lab, `tools/Test-Downloads.ps1` checks the pinned downloads.

### Changed

- **Breaking:** `wingetPackages` is replaced by `clientWingetPackages`; Visual Studio Code moves from the Exchange server to the client.
- **Breaking:** `parentDnsZoneResourceGroup` is required and no longer defaults to `rg-publicdns`.
- **Breaking:** the Exchange ISO is checked against its SHA-256 hash (`exchangeIsoSha256`, default: the hash of the Exchange Server SE ISO). If you use your own `exchangeIsoUri`, set the hash of your ISO or leave `exchangeIsoSha256` empty, otherwise the Exchange installation fails. PowerShell module versions are pinned.
- **Breaking:** the readme became a non-technical overview, and the technical guides moved to `docs/de/` and `docs/en/`. Links to `docs/betrieb.md` and `docs/troubleshooting.md` no longer work.
- Microsoft 365 Apps on the client are activated with an account of the Microsoft 365 demo tenant, not with a company account; the lab info on the client and the documentation say so.

### Fixed

- Deployments complete without intervention: native commands run safely under Windows PowerShell 5.1, transient failures (Exchange setup, AD, DNS, Windows features, IMDS, installers) are retried, domain controller updates wait until all VMs have joined, and run command time limits are above the internal waits.
- When the hardware cluster does not offer `fileServerFinalVmSize`, the file server falls back to the 2-vCPU size of its current family (for example `Standard_D2s_v5`).

## 2026-11-26

### Added

- `labLanguage`: `de` (Mustermann Medien GmbH, Berlin and Hamburg) or `en` (Contoso Ltd, London and Manchester) for users, groups, shares, sample documents, regional settings, mailbox language and AD sites. The 16 Microsoft demo personas are lab users.
- Support links for GitHub Sponsors and Buy Me a Coffee.

### Changed

- **Breaking:** `fileServerDataSizeGB` is replaced by `fileServerDataPercent` (default 90 % of the data disk).

### Fixed

- Exchange setup and the file server permissions no longer fail while the second domain controller replicates for the first time.

## 2026-11-25

### Added

- **Breaking:** file server (`deployFileServer`, on by default; set it to `false` to keep the previous setup) with shares, AGDLP permissions, deliberate legacy issues and generated sample documents of a fictional agency. It creates the data on `fileServerVmSize` (default `Standard_D4s_v5`) and then resizes itself to `fileServerFinalVmSize` (default `Standard_B2s_v2`).
- Remote Desktop Manager on the client with connections to all lab servers (`clientRemoteDesktopManager`, on by default). Every user on the client can read the administrator password there; set the parameter to `false` if lab users must not see it.

### Changed

- Phone numbers in the lab data come from ranges reserved for fiction; the company is located in Berlin.

### Removed

- The exercises, to be reworked and added again later.

## 2026-11-24

### Added

- Optional second domain controller (`deploySecondDc`).
- **Breaking:** Windows 11 client with Microsoft 365 Apps (`deployClient`, on by default; set it to `false` to keep the previous setup; `clientVmSize`, `clientImageSku`, `officeProductId`).
- **Breaking:** auto-shutdown (`autoShutdownTime`, default `1900`): the Exchange server is deallocated every evening. At that time an empty value turned it off.
- Sample recipients, lab info and daily maintenance on the Exchange server; SPF and DMARC records; AD recycle bin.
- Separate network security rules, with their own source for SMTP (`smtpSourcePrefix`).
- Exercises and guides for operations and troubleshooting.
- MIT licence.

### Changed

- **Breaking:** `labUserPassword` is required.

## 2026-11-23

### Added

- *Deploy to Azure* button for TraineeLab.

### Changed

- The parent DNS zone is created only if it does not exist yet; an existing zone only gets the NS delegation of the trainee's subdomain.
- **Breaking:** `parentDnsZoneName` is required and has no default.

## 2026-11-22

### Changed

- **Breaking:** the lab was rebuilt. Exchange Server SE on its own VM and a separate domain controller on Windows Server 2025 replace Exchange 2016 on a domain controller. The template is built from Bicep (`infra/`), with new parameters and a Let's Encrypt certificate through the DNS zone.
