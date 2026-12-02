# Changelog

Notable changes to TraineeLab. The lab has no releases: the *Deploy to Azure* button always deploys the current state of `main`, so changes are listed by the date they reached `main`, newest first.

**Breaking** marks a change that needs different input when you deploy, or that changes behaviour you may rely on. The lab is in development: removed or renamed parameters get no aliases, so check this list before you deploy with saved parameters.

The history starts with the rebuild on 2026-11-22. The earlier Exchange 2016 lab (2019 to 2020) is not covered.

## 2026-12-02

### Added

- Security policy with private vulnerability reporting, contributing guide, code of conduct, issue forms and pull request templates for technical changes and training content (#7).
- Automatic checks of the documentation: links, anchors and language layout; Dependabot for the GitHub Actions (#8).
- This changelog.
- Claude Code configuration for maintainers: a lifecycle reviewer and a training designer with their skills.

### Changed

- The documentation is English only: `docs/en/` moved to `docs/`, the development guide became `CONTRIBUTING.md`, and the rules for the text corpus are in English (#7). German and English remain in the lab data (`labLanguage`) and, in the future, in the training content under `training/de` and `training/en`.
- Changes reach `main` only through pull requests with green CI (#7).

### Removed

- **Breaking:** the German documentation `docs/de/` and the German part of the readme. Links to `docs/de/…` or `docs/en/…` no longer work; use `docs/…` (#7).

## 2026-11-30

### Changed

- **Breaking:** auto-shutdown is mandatory and can no longer be turned off. `autoShutdownTime` (default `1900`) no longer accepts an empty value. The new parameter `autoShutdownTimeZone` (default `W. Europe Standard Time`) selects the time zone. The schedules apply to Exchange, the second domain controller, the client and the file server; the first domain controller is never deallocated. They are created only at the end of the deployment, so a deployment that starts late is not shut down halfway through.
- **Breaking:** the default branch is `main` instead of `master`. The *Deploy to Azure* button and the CI use `main`; links to `master` no longer work (#6).

## 2026-11-27

### Added

- Client: winget packages installed for all users (`clientWingetPackages`, default Visual Studio Code) and kept up to date by a scheduled task; OWA and ECP entries in Remote Desktop Manager.
- Maintainer tools `tools/Test-LabDeployment.ps1` (checks a finished lab) and `tools/Test-Downloads.ps1` (checks pinned downloads); a CI job under Windows PowerShell 5.1.
- The readme became a non-technical overview; technical guides moved to `docs/` (at that time in German and English).

### Changed

- **Breaking:** `wingetPackages` is replaced by `clientWingetPackages`; Visual Studio Code moves from the Exchange server to the client.
- **Breaking:** `parentDnsZoneResourceGroup` is required and no longer defaults to `rg-publicdns`.
- The Exchange ISO is checked against its SHA-256 hash (`exchangeIsoSha256`); PowerShell module versions are pinned.

### Fixed

- Deployments complete without intervention: native commands run safely under Windows PowerShell 5.1, transient failures (Exchange setup, AD, DNS, Windows features, IMDS, installers) are retried, domain controller updates wait until all VMs have joined, and run command time limits are above the internal waits.
- The file server falls back to another 2-vCPU size of the same family when `Standard_B2s_v2` is not available.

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

- File server (`deployFileServer`) with shares, AGDLP permissions, deliberate legacy issues and generated sample documents of a fictional agency. It creates the data on `fileServerVmSize` (default `Standard_D4s_v5`) and then resizes itself to `fileServerFinalVmSize` (default `Standard_B2s_v2`).
- Remote Desktop Manager on the client with connections to all lab servers (`clientRemoteDesktopManager`).

### Changed

- Phone numbers in the lab data come from ranges reserved for fiction; the company is located in Berlin.

### Removed

- The exercises, to be reworked and added again later.

## 2026-11-24

### Added

- Optional second domain controller (`deploySecondDc`) and a Windows 11 client with Microsoft 365 Apps (`deployClient`, `clientVmSize`, `clientImageSku`, `officeProductId`).
- Sample recipients, lab info and daily maintenance on the Exchange server; SPF and DMARC records; AD recycle bin.
- Auto-shutdown (`autoShutdownTime`); separate network security rules, with their own source for SMTP (`smtpSourcePrefix`).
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

- **Breaking:** the lab was rebuilt. Exchange Server SE on its own VM and a separate domain controller on Windows Server 2025 replace Exchange 2016 on a domain controller. The template is built from Bicep (`infra/`), with new parameters, a Let's Encrypt certificate through the DNS zone and a CI that builds the template and checks the scripts.
