# Text corpus of the sample documents

From the files in `<language>/corpus`, `scripts/New-SampleDocuments.ps1` generates Word, Excel, PowerPoint and PDF documents of a fictional advertising agency on the file server. The generated documents are never stored in the repository, only these sources. The deployment parameter `labLanguage` decides which language goes onto the VM.

| Language | Company | Sites | Phone numbers (fictional only) |
| --- | --- | --- | --- |
| `de` | Mustermann Medien GmbH | Berlin (head office), Hamburg | Bundesnetzagentur, media productions: `+49 30 23125-…`, `+49 40 66969-…`, mobile `+49 171 39200…` |
| `en` | Contoso Ltd | London (head office), Manchester | Ofcom drama numbers: `+44 20 7946 0…`, `+44 161 496 0…`, for private persons also `+44 121/113/117 496 0…`, mobile `+44 7700 900…` |

Next to the corpus, each language has `LabUsers.psd1` (AD and Exchange) and `FileServer.psd1` (shares, groups, legacy issues). Both languages tell the same story with the same keys, kinds, IDs and quantities; the English version is adapted to the United Kingdom (UK employment law, UK GDPR, HMRC, £, VAT 20 %), not translated word for word. The 16 Microsoft demo personas are the same in both languages.

| File | Contents |
| --- | --- |
| `Company.psd1` | Script: company, corporate identity, timeline, staff (current and former), customers, suppliers, services, lists, labels, folder names |
| `Texts-Projects.psd1` | Texts around customer projects: request, offer, briefing, concept, draft, correction, approval, report, press release |
| `Texts-Office.psd1` | Minutes, letters, payment reminders, announcements of company events, notes, private matters |
| `Texts-People.psd1` | HR: employment contract, references, job applications, appraisal meetings, onboarding |
| `Texts-Company.psd1` | Policies and handbooks, CI handbook, Entra branding guide, contracts, IT documentation, annual kick-off |

`tools/Build-SampleArtifacts.ps1` packs all `*.psd1` from `<language>/corpus` into `scripts/SampleCorpus.<language>.gz`, without comment lines and indentation. Each package goes to the VM as `userData` and may be at most 48 KB, because `userData` allows 64 KB of Base64. The same script packs the generator into `scripts/Start-SampleDocuments.ps1`. A Pester test checks the size and that the packages match the sources. **Run the build script after every change here or to the generator.**

The generator contains no language and no country: everything that appears in documents, file names and paths comes from `Company.psd1`. Another language needs its own `<language>/corpus` with the same keys; tests check that every key the generator uses exists.

Special lists in `Company.psd1`:

- `Suppliers[].Items` and `Shops[].Items`: items as `Text|price from|price to|unit|quantity up to` (unit and quantity optional), prices with a dot as decimal separator. Exactly one supplier has `Role = 'TaxAdvisor'` (tax advisers: management accounts, payroll); the first supplier is the print shop.
- `Motifs`: advertising media. Without `Match` they can be chosen for any project, with `Match` (regular expression on the project name) only for matching projects, such as the trade show wall for a trade fair appearance. `Pages` = pages or motifs of a series, `Layout` = `Brochure`, `Series` or `Web`. `Format` is the language-neutral ID of the dimensions (entry in `$ShapeSizes` of the generator: `Flyer`, `Poster`, `Ad`, `SocialPost`, `Banner`, `Brochure`, `TradeShowWall`, `SiteSign`, `Vehicle`, `DieCut`, `PosterSeries`, `AdSeries`, `SocialSeries`, `WebDesign`), `File` the start of the file name.
- `Company.Sites`: `Key` = `HQ` (head office) or `Branch`, `Code` = abbreviation in device names (`BER-001`), `Dial` = direct dial with `{0:D3}` for the extension (phone list, private landline numbers in the same town). `Company.Wordmark` = logo of the new CI in two lines; the old logo is `Company.Short` in capitals.
- `Employees[].Department`: ID from `Departments`, `Employees[].Site`: name of a site (`Sites[].Name`).

## Language- and country-specific sections in `Company.psd1`

| Section | Contents |
| --- | --- |
| `Locale` | `Culture` (e.g. `de-DE`: numbers, language in Office files), `Country` (selects how the generator creates tax ID, social security number, ID card number and IBAN; so far only `DE`), formats `Date`, `ReceiptDate`, `Money` (`{0}` = amount), `XlsxDate`, `XlsxMoney`, `ListSeparator`, `PdfZone` (time zone in PDF dates), rates `Vat`, `Mileage` (per `Distance`), `Allowance`, `Tax`, `Social`, `Salutations` (salutation of the contact → letter salutation), `Mobiles` (`Format` with `{0}` = `Min` + random value below `Span`), `PostalCodes` (town = `@(Format, minimum, count)`, otherwise `PostalCode`), `TaxClasses`, `Specimen` (person with a specimen ID card) |
| `Paths` | Share paths of the areas (`Management`, `Marketing`, `Accounting`, `HR`, `Sales`, `IT`, `General`, `Projects`, `Home`, `Scans`, `Archive`); they must exist in `FileServer.psd1` (test). In the archive, an area is named like the last part of its path. |
| `Roles` | SamAccountName per task: `Ceo` (management, signatures), `ManagingDirector` (HR deputy, announcements, CI handbook, payroll list in the home folder), `Accountant`, `Office` (HR and IT), `Designer` (templates), `PrivateFiles` (private folder), `Intern` (no home folder) |
| `Departments`, `Industries` | Display names of the IDs in `Employees[].Department` and `Industry` (customers and texts) |
| `Patterns` | Regular expressions: `Female` (first name), `AcademicTitle`, `Report` (projects with a campaign report), `Thanks` (thank-you letter after the invoice), `Invitation` (invitation instead of rejection), `Agreements` (event → contract title), `Seasons` (project name → start month, first match, `Month` plus random value below `Spread`) |
| `Office` | Names in Office files as in the user interface of the language: default sheet, chart, slide master, placeholders, `Layouts` |
| `Labels` | All labels, including number ranges (`OfferId` …), parts of file names (`…File`, `Brand…`), template placeholders and receipt texts |
| Lists | `BirthPlaces`, `LocalCities` (prize draw), `Phases` (exactly four), `WebMenu` (at least five), `CardBookings`, `PasswordWords`, `NoteNames` |

In `Texts-Company.psd1`, `Policy[].Folder` is a key from `Paths` and `Policy[].Classification` is a key from `Labels` (`Public`, `Internal`, `Confidential`, `Secret`).

## Format

- PowerShell data file (`.psd1`), UTF-8 **with BOM**, LF line endings. Literals only: strings in single quotes, double an apostrophe as `''`, `@( )` and `@{ }`.
- Every text file is a hashtable: key = **kind** (see below), value = list of **entries**.
- An entry is a hashtable with `Text` and optionally:
  - `Industry`: only fits customers of this industry
  - `Voice`: only used when exactly this person writes
  - `Level`, `Grade`, `Event`, `Subject`, `Title`: depending on the kind, see the tables
- Entries without `Industry` or `Voice` can be used generally. **Every kind needs enough general entries** so that there is a text for every combination.
- Separate paragraphs within `Text` with `\n`, written as a real line break in the string (line break inside the single quotes).

## Placeholders

The generator replaces them. Other curly braces are not allowed; a test checks this. The tokens are German in both languages. The examples come from the German corpus.

| Placeholder | Meaning | Example |
| --- | --- | --- |
| `{Firma}` | own company | Mustermann Medien GmbH |
| `{Standort}` | site of the person writing | Berlin |
| `{Kunde}` / `{KundeKurz}` | customer name, long/short | Bäckerei Krume & Kruste KG / Krume und Kruste |
| `{Anrede}` | letter salutation to the customer contact, without comma | Sehr geehrte Frau Böhm |
| `{Ansprechpartner}` | contact at the customer | Frau Annika Böhm |
| `{Branche}`, `{Produkt}`, `{Stadt}` | industry (display name from `Industries`), main product, customer's town | Gastronomie, Brot aus Natursauerteig, Berlin |
| `{Projekt}` | project name | Weihnachtsmailing |
| `{Zielgruppe}`, `{Kanal}`, `{Kanal2}` | from the lists in Company.psd1 | Familien mit Kindern, Instagram, Plakate |
| `{Claim}` | campaign claim | Gut. Von hier. |
| `{Datum}` | date of the document | 14.03.2023 |
| `{Termin}`, `{Termin2}` | later dates (deadline, start) | 28.03.2023 |
| `{Vortermin}` | earlier date (briefing, last meeting) | 02.03.2023 |
| `{Monat}`, `{Jahr}`, `{Quartal}` | period | März, 2023, Q1 |
| `{Betrag}`, `{Budget}` | amount of money with currency, formatted for the locale | 12.450,00 € |
| `{Stunden}`, `{Auflage}`, `{Prozent}` | numbers | 36, 5.000, 18 |
| `{Ich}`, `{IchVorname}` | person writing | Erika Mustermann, Erika |
| `{Kollege}`, `{KollegeVorname}` | another person from the team | Karl Anders, Karl |
| `{Leitung}` | head of the site | Celina Herz |
| `{Mitarbeiter}` | person concerned (HR) | Lea Mayer |
| `{Stelle}` | job title | Mediengestalter/in Digital und Print |
| `{Bewerber}` | name of an applicant | Greta Lorenz |
| `{Eintritt}`, `{Austritt}` | dates of the employment | 01.04.2019 |
| `{Lieferant}` | supplier | Nordlicht Druckerei GmbH |
| `{Motiv}` | description of an image motif | Familie lädt Lastenrad vor dem Laden |

## Industries (`Industry`) and departments (`Department`)

Language-neutral IDs; the display name is in `Industries` and `Departments`.

Industries: `Retail`, `Hospitality` (restaurants and cafés), `Hotel`, `Crafts` (skilled trades), `Health`, `Education`, `Leisure`, `RealEstate`, `Energy`, `IT`, `Club` (clubs and associations), `Culture`.

Departments: `Management`, `Marketing`, `Accounting`, `HR`, `Sales`, `IT`.

## Voices (`Voice`) of the staff

| Voice `de` | Voice `en` | Person (`de` / `en`) | Writing style |
| --- | --- | --- | --- |
| `MMustermann` | `FBloggs` | Max Mustermann / Fred Bloggs, CEO | formal, terse, figures first, no exclamation marks |
| `EMustermann` | `JBloggs` | Erika Mustermann / Jane Bloggs, managing director marketing | warm, motivating, likes exclamation marks, informal address within the team |
| `JDoe` | `OBennett` | John Doe / Oliver Bennett, head of marketing at the head office | bullet points, abbreviations (CW, tbd, asap, FYI), anglicisms in German |
| `KAnders` | `HCarter` | Karl Anders / Harry Carter, designer at the head office | creative, rambling, visual language, dashes |
| `VSpula` | `ECollins` | Veronika Spula / Emily Collins, designer at the head office | precise, structured, numbered |
| `LMayer` | `SPatel` | Lea Mayer / Sophie Patel, junior designer at the head office | casual, young, ":-)", short sentences |
| `CHerz` | `CWhitfield` | Celina Herz / Charlotte Whitfield, head of the branch office | pragmatic, direct, solution-oriented |
| `WErnst` | `GTurner` | Wolfgang Ernst / George Turner, senior designer at the branch office | experienced, a little old-fashioned, "like we used to at …" |
| `JFrick` | `WHughes` | Johann Frick / William Hughes, designer at the branch office | terse, technical (colour profiles, bleed, dpi) |
| `SHarz` | `TWright` | Sascha Harz / Tom Wright, designer at the branch office | humorous, puns |
| `WLonska` | `ZNowak` | Wioletta Lonska / Zofia Nowak, designer at the branch office | careful, friendly, asks questions |
| `RJung` | `DPrice` | Robert Jung / Daniel Price, junior at the branch office | unsure, many questions, apologises |

## Kinds

`Texts-Projects.psd1`

| Kind | Fields | Contents |
| --- | --- | --- |
| `RequestNote` | Text, Voice? | internal note on a new customer request (phone call, e-mail) |
| `OfferIntro`, `OfferClose` | Text | introduction and closing of an offer letter (after `{Anrede},`) |
| `BriefingBackground`, `BriefingAudience` | Text, Industry | background and target group in the briefing |
| `BriefingGoal`, `BriefingMandatory`, `BriefingTiming` | Text | goal, mandatory requirements, schedule in the briefing |
| `ConceptSituation`, `ConceptIdea` | Text, Industry | starting situation, central idea in the concept |
| `ConceptGoals`, `ConceptMeasures`, `ConceptRisks` | Text | goals, measures, risks and open points |
| `Claim` | Text, Industry | short campaign claim |
| `AdCopy` | Text, Industry | ad or flyer copy, 1 to 3 sentences |
| `Motif` | Text, Industry | description of an image motif for image placeholders |
| `CustomerFeedback` | Text | correction request from the customer |
| `InternalComment` | Text, Voice? | comment by a colleague in the Word document |
| `PrintRelease` | Text | print approval by the customer or confirmation to the print shop |
| `ReportSummary`, `ReportLearnings` | Text | result and lessons learned in the campaign report |
| `PressHeadline`, `PressBody`, `PressQuote` | Text | press release |
| `NextStep` | Text | bullet point "next steps" on a slide |
| `CancelNote` | Text, Voice? | note: project cancelled or postponed |

`Texts-Office.psd1`

| Kind | Fields | Contents |
| --- | --- | --- |
| `MinutesTopic` | Title, Text | agenda item with discussion and result, several paragraphs |
| `LetterCustomer` | Subject, Text | letter to customers (confirmation of an appointment, thanks, turn of the year, price adjustment …) |
| `LetterSupplier` | Subject, Text | letter to suppliers (print complaint, framework contract, termination …) |
| `Reminder` | Level (1 or 2), Text | payment reminder, dunning letter |
| `Announcement` | Event, Subject, Text | announcement of a company event, events see below |
| `HomeNote` | Text, Voice? | work note in the person's own home folder |
| `PrivateNote` | Subject, Text | private matters that do not really belong on the server |

Company events (`Event`): `Founding`, `Hamburg`, `Move`, `Rebranding`, `Scanner`, `Homeoffice`, `Anniversary`, `FileServer`, `CustomerLost`, `FrameworkContract`, `Christmas`, `Summer`

`Texts-People.psd1`

| Kind | Fields | Contents |
| --- | --- | --- |
| `ContractParagraph` | Title, Text | section of the employment contract (§ 1 …), complete and in order |
| `Reference` | Grade (1 to 3), Text | employment reference, complete running text per grade |
| `CoverOpening`, `CoverExperience`, `CoverMotivation`, `CoverClosing` | Text | building blocks of a cover letter |
| `CvStation` | Text | entry in the CV |
| `ApplicationReply` | Subject, Text | invitation or rejection to applicants |
| `ReviewNote` | Text | note on an appraisal meeting (confidential) |
| `Warning` | Text | formal warning (strictly confidential) |
| `OnboardingSlide` | Title, Text | slide "Welcome to {Firma}", bullet points separated by `\n` |

`Texts-Company.psd1`

| Kind | Fields | Contents |
| --- | --- | --- |
| `Policy` | Title, Folder, Classification, Sections | complete policy; Sections = list of `@{ Title; Text }` |
| `CiHandbook` | Title, Text | chapter of the corporate design handbook |
| `BrandingGuide` | Title, Text | chapter of the Entra branding guide |
| `SignInText` | Title, Text | texts for the sign-in page (short hint, long hint, support, footer) |
| `Agreement` | Title, Party, Sections | contract with sections (lease, leasing, maintenance, framework contract) |
| `ItDoc` | Title, Text | IT documentation (file server migration, backup, network) |
| `KickoffSlide` | Title, Text | slide of the management's annual kick-off |

## Writing rules

- **Specific rather than general:** real figures, dates, places, names through placeholders, decisions, also disagreement, open points, references to earlier meetings.
- **No filler phrases:** not „in der heutigen schnelllebigen Welt“, „ganzheitlich“, „Synergien heben“, „spannende Reise“ or "in today's fast-paced world", "holistic", "leverage synergies", "exciting journey". No lists just for the sake of listing.
- The length fits the kind: notes are short, policies and concepts detailed.
- Make the voices recognisable. In notes and minutes, occasional typos and colloquial language are allowed.
- **Fictional data only:**
  - Domains only `*.example.com`, `*.example.org` or `*.example.net`.
  - Phone numbers only from the ranges in the table at the top: German corpus `+49 30 23125-…` (Berlin) or `+49 40 66969-…` (Hamburg), English corpus the Ofcom drama numbers. For private persons the generator also uses the mobile numbers from `Locale.Mobiles`.
  - No real companies, brands or people.
- No emojis: the PDF output only knows WinAnsi. Allowed are umlauts, ß, €, £, –, „“, “” and •.
- English corpus: British spelling, placeholder tokens stay German (`{Firma}`, `{Kunde}` …), always double apostrophes (`don''t`). No file may be larger than its German counterpart, otherwise the package does not fit into `userData`.
- **No typographic apostrophes ‚ ‘ ’.** PowerShell treats them like `'` and ends the string. Double a straight `'` instead: `''`.
