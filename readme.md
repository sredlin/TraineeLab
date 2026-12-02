# Trainee Lab (Azure)

[![Deploy to Azure](https://aka.ms/deploytoazurebutton)](https://portal.azure.com/#create/Microsoft.Template/uri/https%3A%2F%2Fraw.githubusercontent.com%2Fsredlin%2FTraineeLab%2Fmain%2Fazuredeploy.json)
[![GitHub Sponsors](https://img.shields.io/badge/GitHub%20Sponsors-sponsor-EA4AAA?logo=githubsponsors&logoColor=white)](https://github.com/sponsors/sredlin)
[![Buy Me a Coffee](https://img.shields.io/badge/Buy%20Me%20a%20Coffee-support-FFDD00?logo=buymeacoffee&logoColor=black)](https://buymeacoffee.com/sredlin)

*A complete Microsoft company environment for learning and practice, deployed to Azure in one click.*

Trainee Lab builds the IT of a fictional company in Azure, fully set up: Active Directory, Exchange Server, a file server and a Windows 11 workstation with Microsoft 365 Apps. Staff, mailboxes, department folders and twelve years of company documents are already in place. Here you can practise, experiment, break things and start over, without any production system noticing.

## Contents

- [What is it for?](#what-is-it-for)
- [Who is it for?](#who-is-it-for)
- [What everyone gets](#what-everyone-gets)
- [What is inside?](#what-is-inside)
- [What can you practise?](#what-can-you-practise)
- [Quick start](#quick-start)
- [Costs](#costs)
- [Documentation](#documentation)
- [Contribute](#contribute)
- [Support the project](#support-the-project)
- [Licence](#licence)

## What is it for?

Anyone learning IT infrastructure needs an environment where mistakes are allowed. Real systems are off limits for that. Building a lab by hand takes trainers a lot of time and ends up slightly different for every trainee. On top of that, such a lab is only set up technically: it has no history and has never been lived in. There are no colleagues, no folders and permissions that have grown over the years, no old files.

Trainee Lab solves this:

- **The same environment, every time.** Every deployment delivers the same starting point, with no manual work. All trainees start equal, results are comparable.
- **Breaking things is allowed.** If the lab is misconfigured, delete it and deploy it again. Everything is back to day one.
- **Lived-in, not empty.** Instead of an empty domain there is a company with twelve years of history: sites, staff, distribution groups, shares, documents and the typical legacy issues of environments that have grown over time.
- **One lab per trainee**, independent of everyone else.

## Who is it for?

### Trainees

- A company you can get your hands on: colleagues with mailboxes, departments, distribution groups, meeting rooms, shares and plenty of documents.
- Start like in the office: sign in to your own Windows 11 workstation with Outlook, Word and co., and continue from there to all servers.
- Experiment without fear: whatever breaks is back after a rebuild.
- Real tasks rather than dry runs: grown permissions, old files and data protection issues are waiting to be cleaned up.

### Microsoft enthusiasts

- Current on-premises stack: Active Directory, Exchange Server SE, Windows Server 2025, Windows 11 with Microsoft 365 Apps.
- Own public mail domain with a real certificate from Let's Encrypt, just like a real company.
- Entirely as code in the repository: see how such an environment can be built automatically.
- Starting point for the journey to the cloud: Entra Connect, Exchange Hybrid, SharePoint Online.

## What everyone gets

- **Safely isolated:** Each lab runs in its own Azure resource group, with no connection to the production environment or the company tenant, and can only be reached from approved IP addresses.
- **Few permissions needed:** No Entra roles in the production tenant, only permissions on your own resource group and the shared DNS zone. Trainees hold Entra admin roles only in the Microsoft 365 demo tenant.
- **Builds and checks itself:** The lab is set up without intervention and can be checked automatically for completeness at the end.
- **Costs under control:** The servers shut down by themselves in the evening, and the file server shrinks after setup.
- **Current and supported:** Exchange Server SE, Windows Server 2025, Windows 11.
- **English or German:** company, staff, documents and workstation in English (Contoso Ltd) or German (Mustermann Medien GmbH).
- **Licences:** Azure is billed pay-as-you-go, including the Windows Server licences. Windows 11 and Microsoft 365 Apps are covered by the Microsoft 365 E5 licence in the demo tenant (a CDX tenant or, alternatively, a Microsoft 365 E5 trial), and Exchange runs as a 180-day trial without a product key. Details in [Deployment](docs/deployment.md#prerequisites).

## What is inside?

```mermaid
flowchart LR
    subgraph LAB[Your own lab in Azure]
        CL[Windows 11 workstation<br/>domain-joined<br/>Microsoft 365 Apps]
        FS[File server<br/>Shares, documents]
        DC[Domain controller<br/>Active Directory, DNS]
        EX[Exchange Server SE<br/>Email, calendar]
        CL --> FS
        CL --> DC
        CL --> EX
        FS --> DC
        EX --> DC
    end
    subgraph M365["Microsoft 365 demo tenant (set up manually)"]
        SPO[SharePoint Online]
        ENTRA[Entra ID]
        MORE["Intune, Purview, ..."]
        EXO[Exchange Online]
    end
    TRAINEE((Trainee)) -->|Remote Desktop| CL
    INTERNET((Internet)) -->|Outlook on the web, email| EX
    FS -.->|Migration| SPO
    DC -.->|Entra Connect| ENTRA
    EX -.->|Exchange Hybrid| EXO
    style M365 stroke-dasharray: 5 5
```

The deployment builds everything inside the lab. The Microsoft 365 demo tenant (dashed) is not part of it and is set up manually; the dashed connections are set up as exercises.

- **The company:** a fictional advertising agency; in English Contoso Ltd with offices in London and Manchester, in German Mustermann Medien GmbH in Berlin and Hamburg.
- **The staff:** 28 users with mailbox, department, manager and phone numbers, including the 16 well-known Microsoft demo personas such as Adele Vance or Megan Bowen.
- **The servers:**
  - Domain controller with Active Directory and DNS, optionally a second one for resilience
  - Exchange Server SE with mailboxes, distribution groups, shared mailboxes, meeting rooms and Outlook on the web
  - File server with department, project, archive and scan shares plus personal home folders
  - Domain-joined Windows 11 workstation with Microsoft 365 Apps, Outlook ready to use, Visual Studio Code and Remote Desktop Manager to reach all servers
- **The data:** around 230 GB of Word, Excel, PowerPoint and PDF files from twelve years of company history, from client projects through accounting and HR to corporate design.
- **The legacy issues:** built in on purpose, as in any environment that has grown over time: copies and old versions, permissions for individual users instead of groups, job applications readable by everyone, permissions of an intern deleted long ago, a private folder no admin can access, and a scan share with full control for everyone.

## What can you practise?

From your own data centre to the cloud, for example:

- **Active Directory:** manage users, groups and OUs, Group Policy, sites, a second domain controller and resilience, restore deleted objects
- **DNS and certificates:** internal and public name resolution, renew and bind certificates
- **Exchange:** mailboxes, distribution groups, shared mailboxes and rooms, permissions, updates
- **File server:** shares and permissions following AGDLP, find, assess and fix legacy issues, data protection
- **Hybrid:** Entra Connect to synchronise with the Microsoft 365 demo tenant (not the company tenant), Exchange Hybrid and mailbox migration to Exchange Online
- **Cloud migration:** move files from the file server to SharePoint Online
- **Extensible:** further hybrid and Microsoft 365 topics such as Intune, Purview and much more

## Quick start

1. **Prepare:** an Azure subscription with permissions on your own resource group, initials and DNS zone from your trainer, your own public IP address and an account with a Microsoft 365 E5 licence in the demo tenant (CDX or Microsoft 365 E5 trial).
2. **Deploy:** click *Deploy to Azure* at the top and fill in the form.
3. **Wait:** the lab builds itself without intervention, including updates and sample data. This takes several hours, so it is best to start in the morning.
4. **Get going:** sign in to the Windows 11 workstation via Remote Desktop; from there you can reach all servers.

All prerequisites, settings and first steps: [Deployment](docs/deployment.md).

## Costs

The lab runs in your own Azure subscription and incurs costs as long as it exists. The largest item is the Exchange server. To keep it affordable:

- Exchange server, workstation and file server shut down by themselves every evening. Servers that are shut down only cost their storage.
- The domain controller is small and deliberately keeps running so that Active Directory stays stable.
- The file server only runs with more power during setup and shrinks itself afterwards.
- When the lab is no longer needed, it is deleted completely.

Budgets, early shutdown and removal: [Operations](docs/operations.md#keep-an-eye-on-costs).

## Documentation

| Document | For | Contents |
| --- | --- | --- |
| [Deployment](docs/deployment.md) | anyone setting up a lab | prerequisites, permissions, licences, parameters, duration, first steps |
| [Trainer guide](docs/trainer.md) | trainers | prepare labs for a group of trainees, check them and remove them at the end |
| [Architecture](docs/architecture.md) | Microsoft enthusiasts, the technically curious | design, network, servers, sequence and logs, supportability, certificate |
| [Operations](docs/operations.md) | trainees, trainers | start and stop, new IP address, check the lab, file server, costs, removal |
| [Troubleshooting](docs/troubleshooting.md) | trainees, trainers | help when something does not work |
| [Changelog](CHANGELOG.md) | trainees, trainers, contributors | what changed and when, including changes that need different input when deploying |
| [Contributing](CONTRIBUTING.md) | contributors | how to take part, project rules, build, tests, acceptance |
| [Text corpus](scripts/data/README.md) | contributors | rules for the sample documents |

## Contribute

Bug reports, ideas, documentation, training content and code are welcome, in English or German. How to take part: [Contributing](CONTRIBUTING.md). Please report security problems privately as described in the [security policy](.github/SECURITY.md).

## Support the project

The lab is free and open source. If you would like to support its further development, you can do so via [GitHub Sponsors](https://github.com/sponsors/sredlin) or [Buy Me a Coffee](https://buymeacoffee.com/sredlin). Thank you!

## Licence

[MIT](LICENSE). The lab downloads Exchange Server, Microsoft 365 Apps, CSS-Exchange and other software from the vendors at runtime. Their licence terms apply.
