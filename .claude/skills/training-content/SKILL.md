---
name: training-content
description: Structure, templates and quality criteria for TraineeLab training content in training/lessons and training/exercises (German and English). Use when creating, revising or reviewing lessons or exercises.
---

# Training content

## Three areas, no overlap

| Area | Purpose | Reader's question |
| --- | --- | --- |
| `docs/` | run the lab | How do I deploy, operate and repair the lab? |
| `training/lessons/{de,en}/` | understand | What is this, why does it exist, how does it work? |
| `training/exercises/{de,en}/` | apply | Can I solve this on my own in my lab? |

- Explanations live only in lessons. Exercises link to the lesson instead of repeating it.
- A lesson never gives away an exercise solution. Its guided walkthrough only shows and inspects (read-only commands and views).

## Files

- One file per chapter, same name in all four folders: `NN-topic.md` (two digits, English kebab-case), e.g. `training/lessons/de/08-file-server.md` and `training/exercises/en/08-file-server.md`.
- Exercises inside a chapter file are numbered 8.1, 8.2, …
- `training/README.md` (English first, then German): learning path with chapters and levels, and "How to work": placeholders, tools, how to check results, what to do after breaking something.
- Templates: [lesson-template.md](lesson-template.md), [exercise-template.md](exercise-template.md). Read only the one you need.
- Line 3 of every file is the language switcher, English first: `**English** · [Deutsch](../de/NN-topic.md)` or `[English](../en/NN-topic.md) · **Deutsch**`.

## Front matter

Both types: `title`, `chapter`, `duration`, `last_reviewed` (YYYY-MM-DD, date of the last technical and didactic check), `products` (list), `lab` (required lab components or deployment parameters, e.g. `deploySecondDc`, `deployClient`, `deployFileServer`, `Microsoft 365 demo tenant`; empty list if none). Lessons also have `level`: 1 = ★ beginner, 2 = ★★ advanced, 3 = ★★★ expert. Exercises state their level individually.

## German and English

- Same structure, headings and content in both languages. Write German first, then the English version; translate the meaning, not word by word.
- Address the reader directly: "du" in German, "you" in English.
- Product names as in `.claude/skills/microsoft-lifecycle-check/terminology.md` (for example "Outlook im Web", "Exchange Admin Center").
- Each language has its own fictional company and data: German Mustermann Medien GmbH (Berlin, Hamburg) from `scripts/data/de/`, English Contoso Ltd (London, Manchester) from `scripts/data/en/`. Use the matching people, departments and shares.

## Lab facts

- Placeholders as in `docs/`: `<k>` / `<K>` = trainee initials in lower / upper case, `<zone>` = parent DNS zone, `<tenant>` = Microsoft 365 demo tenant. Servers `<K>-DC01`, `<K>-DC02` (optional), `<K>-EX01`, `<K>-FS01`, `<K>-CL01`; AD domain `<k>.intern`; mail domain `<k>.<zone>`.
- Verify every lab-specific statement against the repo: people, groups and departments in `scripts/data/{de,en}/LabUsers.psd1`; shares, folders, permissions and the built-in legacy issues in `scripts/data/{de,en}/FileServer.psd1`; optional components and parameters in `infra/main.bicep`.
- Microsoft 365 topics (Microsoft Entra ID, SharePoint Online, Purview) run in the trainee's Microsoft 365 demo tenant, never in a company tenant.
- Fictional data only from reserved ranges (see CLAUDE.md).

## Technical accuracy

- Back every technical statement (procedure, cmdlet, parameter, menu path, default, limit) with Microsoft Learn (`microsoft_docs_search`) and link it under "Further reading".
- Use current tools and names: Microsoft Graph PowerShell instead of MSOnline or AzureAD, Exchange admin center instead of ECP.
- Prefer navigation paths in text over screenshots; screenshots age quickly.
- List everything you could not verify at the end of your answer under **For technical review** (claim, file, why unsure). The main session decides whether the lifecycle reviewer checks it.

## Quality criteria (also the review checklist)

1. Objectives are concrete and observable (explain, distinguish, configure, troubleshoot): 3–5 per lesson, 1–2 per exercise.
2. Every lesson objective is practised by at least one exercise; every exercise objective is covered by the lesson.
3. The lesson does not anticipate any exercise solution.
4. Progression: prerequisites are named, levels rise within and across chapters, no dependency on later chapters.
5. Tasks say what to achieve, not how; they allow only one reasonable reading; the scenario is realistic (for example a ticket from a named colleague of the fictional company).
6. Success criteria are checkable: a command with expected output, or an observable state.
7. Hints are staged (direction, then tool, then nearly the solution). The model solution explains why, with GUI and PowerShell where both exist.
8. Exercises that change the lab say so and explain how to reset, or that a redeployment resets it.
9. No duplication between lessons, exercises and docs; link instead.
10. German and English say the same.
11. Feasible in the deployed lab: required components are in the front matter; nothing needs a company tenant or real data.

## Review mode

When asked to review, do not edit. For each file report the findings (criterion number, location, problem, suggestion), then the front matter and heading check against the templates, then **For technical review**.
