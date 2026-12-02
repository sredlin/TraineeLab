#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '5.0.0' }

# Prueft die Dokumentation: Links und Anker in allen Markdown-Dateien ausserhalb von .claude und in den
# Issue-Formularen, Links auf Vorlagen und die Sprachstruktur. Deutsch und Englisch gibt es nur in
# scripts/data/<Sprache> und training/<Sprache>; alles andere ist Englisch und hat keinen Sprachumschalter.

BeforeDiscovery {
    $repoRoot = Split-Path -Path $PSScriptRoot -Parent
    # -Force, weil pwsh unter Linux Ordner mit Punkt (.github) sonst auslaesst. Gefiltert wird der Pfad relativ
    # zum Repository, damit ein Repository unter einem Ordner wie .claude/worktrees nicht herausfaellt.
    $docFiles = @(
        Get-ChildItem -LiteralPath $repoRoot -Recurse -File -Force -Filter '*.md'
        Get-ChildItem -LiteralPath (Join-Path $repoRoot '.github/ISSUE_TEMPLATE') -File -Force -Filter '*.yml'
    ) | ForEach-Object {
        @{ Name = $_.FullName.Substring($repoRoot.Length).TrimStart('\', '/').Replace('\', '/'); Path = $_.FullName }
    } | Where-Object { $_.Name -notmatch '^\.(git|vs|vscode|claude)/' }
    $hasTraining = Test-Path -LiteralPath (Join-Path $repoRoot 'training')
}

BeforeAll {
    $repoRoot = Split-Path -Path $PSScriptRoot -Parent
    $repoUrl = 'https://github\.com/sredlin/TraineeLab'
    $languages = 'de', 'en'
    # Mittelpunkt des Sprachumschalters; die Testdatei bleibt ASCII.
    $dot = [string][char]0x00B7
    # Eine Zeile, die English und Deutsch nennt und eines davon verlinkt, ist ein Sprachumschalter.
    $switcherPattern = '(?m)^(?=.*\bEnglish\b)(?=.*\bDeutsch\b).*\[(English|Deutsch)\]\('

    function Get-RelativePath([string]$FullName) {
        $FullName.Substring($repoRoot.Length).TrimStart('\', '/').Replace('\', '/')
    }

    function Get-DocText([string]$Path) {
        [IO.File]::ReadAllText($Path, [Text.Encoding]::UTF8)
    }

    function Get-DocFile {
        Get-ChildItem -LiteralPath $repoRoot -Recurse -File -Force -Filter '*.md' |
            Where-Object { (Get-RelativePath -FullName $_.FullName) -notmatch '^\.(git|vs|vscode|claude)/' }
    }

    # Zeilen ausserhalb von Codebloecken. Ein Block endet erst mit einem Zaun aus demselben Zeichen, der
    # mindestens so lang ist wie der oeffnende.
    function Get-ProseLine([string]$Path) {
        $fence = $null
        foreach ($line in ((Get-DocText -Path $Path) -split '\r?\n')) {
            if ($line -match '^ {0,3}(`{3,}|~{3,})') {
                $marker = $Matches[1]
                if (-not $fence) { $fence = $marker; continue }
                if ($marker[0] -eq $fence[0] -and $marker.Length -ge $fence.Length -and $line.Trim() -eq $marker) { $fence = $null; continue }
            }
            if (-not $fence) { $line }
        }
    }

    # Anker wie GitHub aus dem dargestellten Text: Linkziele und HTML-Tags fallen weg, dann klein, nur Buchstaben,
    # Ziffern, Leerzeichen, - und _; Leerzeichen werden zu -, doppelte Ueberschriften bekommen -1, -2 usw.
    function Get-Anchor([string]$Path) {
        $seen = @{}
        $anchors = New-Object System.Collections.Generic.List[string]
        foreach ($line in (Get-ProseLine -Path $Path)) {
            if ($line -match '^ {0,3}#{1,6}[ \t]+(.+?)(?:[ \t]+#+)?[ \t]*$') {
                $text = [regex]::Replace($Matches[1], '\[([^\]]*)\]\([^)]*\)', '$1')
                $text = [regex]::Replace($text, '<[^>]+>', '')
                $slug = [regex]::Replace($text.ToLowerInvariant(), '[^\p{L}\p{N}\p{Mn} _-]', '').Replace(' ', '-')
                if ($seen.ContainsKey($slug)) {
                    $seen[$slug]++
                    $anchors.Add("$slug-$($seen[$slug])")
                }
                else {
                    $seen[$slug] = 0
                    $anchors.Add($slug)
                }
            }
            foreach ($match in [regex]::Matches($line, '<a\s[^>]*\b(?:id|name)="([^"]+)"')) { $anchors.Add($match.Groups[1].Value) }
        }
        , $anchors.ToArray()
    }

    # Relative Links (Markdown, Referenzen, href und src) ausserhalb von Code und absolute Links auf Dateien in
    # diesem Repository (blob/main, tree/main).
    function Get-LinkTarget([string]$Path) {
        $prose = [regex]::Replace(((Get-ProseLine -Path $Path) -join "`n"), '`[^`\n]+`', '')
        $relativeLinks = @(
            [regex]::Matches($prose, '\]\(<([^>\n]+)>') | ForEach-Object { $_.Groups[1].Value }
            [regex]::Matches($prose, '\]\(([^)\s<]+)(?:[ \t]+(?:"[^"]*"|''[^'']*''))?\)') | ForEach-Object { $_.Groups[1].Value }
            [regex]::Matches($prose, '(?m)^ {0,3}\[[^\]]+\]:[ \t]*<?([^\s>]+)') | ForEach-Object { $_.Groups[1].Value }
            [regex]::Matches($prose, '\b(?:href|src)="([^"]+)"') | ForEach-Object { $_.Groups[1].Value }
        )
        foreach ($link in $relativeLinks) {
            if ($link -match '^[a-zA-Z][a-zA-Z0-9+.-]*:') { continue }
            $file, $anchor = $link -split '#', 2
            $file = [uri]::UnescapeDataString(($file -split '\?', 2)[0])
            $target = if (-not $file) { $Path }
            elseif ($file.StartsWith('/')) { Join-Path $repoRoot $file.Substring(1) }
            else { Join-Path (Split-Path -Path $Path -Parent) $file }
            [pscustomobject]@{ Link = $link; File = [IO.Path]::GetFullPath($target); Anchor = $anchor }
        }
        $absolutePattern = $repoUrl + '/(?:blob|tree)/main/([^\s)"''<>?#*\x60\]]+)(?:#([^\s)"''<>*\x60\]]+))?'
        foreach ($match in [regex]::Matches((Get-DocText -Path $Path), $absolutePattern)) {
            $file = [uri]::UnescapeDataString($match.Groups[1].Value.TrimEnd('.', ',', ';', ':'))
            $anchor = $match.Groups[2].Value.TrimEnd('.', ',', ';', ':')
            [pscustomobject]@{ Link = $match.Value; File = [IO.Path]::GetFullPath((Join-Path $repoRoot $file)); Anchor = $anchor }
        }
    }
}

Describe 'Dokument <Name>' -ForEach $docFiles {
    BeforeAll {
        $links = @(Get-LinkTarget -Path $Path)
    }

    It 'verlinkt nur Dateien und Ordner, die es gibt' {
        @($links | Where-Object { -not (Test-Path -LiteralPath $_.File) } | ForEach-Object Link) | Should -BeNullOrEmpty
    }

    It 'verlinkt nur Anker, die es in der Zieldatei gibt' {
        @($links | Where-Object {
                $_.Anchor -and $_.File -like '*.md' -and (Test-Path -LiteralPath $_.File -PathType Leaf) -and
                (Get-Anchor -Path $_.File) -notcontains [uri]::UnescapeDataString($_.Anchor)
            } | ForEach-Object Link) | Should -BeNullOrEmpty
    }

    It 'verweist nur auf Issue- und PR-Vorlagen, die es gibt' {
        $templatePattern = $repoUrl + '/(issues/new|compare/[^?\s)]*)\?(?:[^\s)#]*&)?template=([\w.-]+)'
        $missing = foreach ($match in [regex]::Matches((Get-DocText -Path $Path), $templatePattern)) {
            $folder = if ($match.Groups[1].Value -eq 'issues/new') { '.github/ISSUE_TEMPLATE' } else { '.github/PULL_REQUEST_TEMPLATE' }
            if (-not (Test-Path -LiteralPath (Join-Path (Join-Path $repoRoot $folder) $match.Groups[2].Value))) { $match.Value }
        }
        @($missing) | Should -BeNullOrEmpty
    }
}

Describe 'Sprachstruktur' {
    It 'hat Sprachordner und -dateien nur unter scripts/data und training' {
        $found = Get-ChildItem -LiteralPath $repoRoot -Force | Where-Object { $_.Name -notin '.git', '.vs', '.vscode', '.claude' } |
            ForEach-Object { $_; if ($_.PSIsContainer) { Get-ChildItem -LiteralPath $_.FullName -Recurse -Force } } |
            Where-Object { $_.Name -match $(if ($_.PSIsContainer) { '^(de|en)([-_][a-z]{2})?$' } else { '\.(de|en)\.md$' }) } |
            ForEach-Object { Get-RelativePath -FullName $_.FullName } |
            Where-Object { $_ -notmatch '^(scripts/data|training)/(de|en)(/|$)' }
        @($found) | Should -BeNullOrEmpty
    }

    It 'hat Sprachumschalter nur unter training/de und training/en' {
        $withSwitcher = Get-DocFile | Where-Object {
            (Get-RelativePath -FullName $_.FullName) -notmatch '^training/(de|en)/' -and
            ((Get-ProseLine -Path $_.FullName) -join "`n") -match $switcherPattern
        } | ForEach-Object { Get-RelativePath -FullName $_.FullName }
        @($withSwitcher) | Should -BeNullOrEmpty
    }
}

Describe 'Ausbildungsinhalte unter training' -Skip:(-not $hasTraining) {
    BeforeAll {
        function Get-TrainingFile([string]$Language) {
            $base = Join-Path $repoRoot "training/$Language"
            if (Test-Path -LiteralPath $base) {
                Get-ChildItem -LiteralPath $base -Recurse -File -Force | ForEach-Object { $_.FullName.Substring($base.Length + 1).Replace('\', '/') } | Sort-Object
            }
        }
    }

    It 'enthaelt genau die Sprachordner de und en' {
        $entries = @(Get-ChildItem -LiteralPath (Join-Path $repoRoot 'training') -Force | ForEach-Object Name)
        $problems = @($languages | Where-Object { $entries -notcontains $_ } | ForEach-Object { "fehlt: training/$_" }) +
            @($entries | Where-Object { $languages -notcontains $_ } | ForEach-Object { "zusaetzlich: training/$_" })
        $problems | Should -BeNullOrEmpty
    }

    It 'hat in de und en dieselben Dateien' {
        $german = @(Get-TrainingFile -Language 'de')
        $english = @(Get-TrainingFile -Language 'en')
        $different = @($german | Where-Object { $english -notcontains $_ } | ForEach-Object { "nur de: $_" }) +
            @($english | Where-Object { $german -notcontains $_ } | ForEach-Object { "nur en: $_" })
        $different | Should -BeNullOrEmpty
    }

    It 'hat in Zeile 3 den Sprachumschalter auf die gleichnamige Datei' {
        $wrong = foreach ($language in $languages) {
            $other = if ($language -eq 'de') { 'en' } else { 'de' }
            foreach ($relativePath in (Get-TrainingFile -Language $language | Where-Object { $_ -like '*.md' })) {
                $link = ('../' * $relativePath.Split('/').Count) + "$other/$relativePath"
                $expected = if ($language -eq 'en') { "**English** $dot [Deutsch]($link)" } else { "[English]($link) $dot **Deutsch**" }
                $lines = (Get-DocText -Path (Join-Path $repoRoot "training/$language/$relativePath")) -split '\r?\n'
                if ($lines.Count -lt 3 -or $lines[2].Trim() -ne $expected) { "training/$language/$relativePath" }
            }
        }
        @($wrong) | Should -BeNullOrEmpty
    }
}
