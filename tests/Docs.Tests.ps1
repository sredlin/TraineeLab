#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '5.0.0' }

# Prueft die Dokumentation: Links und Anker in allen Markdown-Dateien (ohne .claude) und in den Issue-Formularen,
# Links auf Vorlagen und die Sprachstruktur. Deutsch und Englisch gibt es nur in scripts/data/<Sprache> und
# training/<Sprache>, alles andere ist Englisch und hat keinen Sprachumschalter.

BeforeDiscovery {
    $repoRoot = Split-Path -Path $PSScriptRoot -Parent
    # -Force, weil pwsh unter Linux Ordner mit Punkt (.github) sonst auslaesst.
    $docFiles = @(
        Get-ChildItem -Path $repoRoot -Recurse -File -Force -Filter '*.md'
        Get-ChildItem -Path (Join-Path $repoRoot '.github/ISSUE_TEMPLATE') -File -Force -Filter '*.yml'
    ) | Where-Object { $_.FullName -notmatch '[\\/]\.(git|vs|vscode|claude)[\\/]' } | ForEach-Object {
        @{ Name = $_.FullName.Substring($repoRoot.Length + 1).Replace('\', '/'); Path = $_.FullName }
    }
    $hasTraining = (Test-Path -Path (Join-Path $repoRoot 'training/de')) -and (Test-Path -Path (Join-Path $repoRoot 'training/en'))
}

BeforeAll {
    $repoRoot = Split-Path -Path $PSScriptRoot -Parent
    $repoUrl = 'https://github\.com/sredlin/TraineeLab'
    # Mittelpunkt des Sprachumschalters; die Testdatei bleibt ASCII.
    $dot = [string][char]0x00B7
    $switcherPattern = '(?m)^[ \t]*(\*\*(English|Deutsch)\*\*|\[(English|Deutsch)\]\([^)]*\))[ \t]*' + $dot + '[ \t]*(\*\*(English|Deutsch)\*\*|\[(English|Deutsch)\]\([^)]*\))[ \t]*$'

    function Get-DocText([string]$Path) {
        [IO.File]::ReadAllText($Path, [Text.Encoding]::UTF8)
    }

    function Get-DocFile {
        Get-ChildItem -Path $repoRoot -Recurse -File -Force -Filter '*.md' |
            Where-Object { $_.FullName -notmatch '[\\/]\.(git|vs|vscode|claude)[\\/]' }
    }

    # Codebloecke und Inline-Code enthalten Beispiele, keine Links.
    function Get-TextWithoutCode([string]$Text) {
        $withoutBlocks = [regex]::Replace($Text, '(?ms)^[ \t]*(```|~~~).*?^[ \t]*\1[^\r\n]*$', '')
        [regex]::Replace($withoutBlocks, '`[^`\r\n]+`', '')
    }

    # Anker wie GitHub: klein, nur Buchstaben, Ziffern, Leerzeichen, - und _, Leerzeichen werden zu -,
    # doppelte Ueberschriften bekommen -1, -2 usw.
    function Get-Anchor([string]$Path) {
        $seen = @{}
        $anchors = New-Object System.Collections.Generic.List[string]
        $inFence = $false
        foreach ($line in ((Get-DocText -Path $Path) -split '\r?\n')) {
            if ($line -match '^[ \t]*(```|~~~)') { $inFence = -not $inFence; continue }
            if ($inFence) { continue }
            if ($line -match '^#{1,6}[ \t]+(.+?)[ \t]*#*[ \t]*$') {
                $slug = [regex]::Replace($Matches[1].ToLowerInvariant(), '[^\p{L}\p{N}\p{Mn} _-]', '').Replace(' ', '-')
                if ($seen.ContainsKey($slug)) {
                    $seen[$slug]++
                    $anchors.Add("$slug-$($seen[$slug])")
                }
                else {
                    $seen[$slug] = 0
                    $anchors.Add($slug)
                }
            }
        }
        , $anchors.ToArray()
    }

    # Relative Markdown-Links und absolute Links auf Dateien in diesem Repository (blob/main, tree/main).
    function Get-LinkTarget([string]$Path) {
        $text = Get-TextWithoutCode -Text (Get-DocText -Path $Path)
        $directory = Split-Path -Path $Path -Parent
        foreach ($match in [regex]::Matches($text, '\]\(<?([^)\s>]+)>?(?:[ \t]+"[^"]*")?\)')) {
            $link = $match.Groups[1].Value
            if ($link -match '^[a-zA-Z][a-zA-Z0-9+.-]*:') { continue }
            $file, $anchor = $link -split '#', 2
            $target = if ($file) { Join-Path $directory ([uri]::UnescapeDataString($file)) } else { $Path }
            [pscustomobject]@{ Link = $link; File = [IO.Path]::GetFullPath($target); Anchor = $anchor }
        }
        foreach ($match in [regex]::Matches((Get-DocText -Path $Path), "$repoUrl/(?:blob|tree)/main/([^\s)`"'<>?#]+)(?:#([^\s)`"'<>]+))?")) {
            $target = Join-Path $repoRoot ([uri]::UnescapeDataString($match.Groups[1].Value))
            [pscustomobject]@{ Link = $match.Value; File = [IO.Path]::GetFullPath($target); Anchor = $match.Groups[2].Value }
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
        $missing = foreach ($match in [regex]::Matches((Get-DocText -Path $Path), "$repoUrl/(issues/new|compare/[^?\s)]*)\?(?:[^\s)#]*&)?template=([\w.-]+)")) {
            $folder = if ($match.Groups[1].Value -eq 'issues/new') { '.github/ISSUE_TEMPLATE' } else { '.github/PULL_REQUEST_TEMPLATE' }
            if (-not (Test-Path -LiteralPath (Join-Path (Join-Path $repoRoot $folder) $match.Groups[2].Value))) { $match.Value }
        }
        @($missing) | Should -BeNullOrEmpty
    }
}

Describe 'Sprachstruktur' {
    It 'hat Ordner de und en nur unter scripts/data und training' {
        $languageFolders = Get-ChildItem -Path $repoRoot -Directory -Force | Where-Object { $_.Name -notin '.git', '.vs', '.vscode' } |
            ForEach-Object { $_; Get-ChildItem -Path $_.FullName -Recurse -Directory -Force } |
            Where-Object { $_.Name -cin 'de', 'en' } |
            ForEach-Object { $_.FullName.Substring($repoRoot.Length + 1).Replace('\', '/') } |
            Where-Object { $_ -notmatch '^(scripts/data|training)/(de|en)$' }
        @($languageFolders) | Should -BeNullOrEmpty
    }

    It 'hat Sprachumschalter nur unter training' {
        $withSwitcher = Get-DocFile |
            Where-Object { $_.FullName.Substring($repoRoot.Length + 1).Replace('\', '/') -notlike 'training/*' } |
            Where-Object { (Get-DocText -Path $_.FullName) -match $switcherPattern } |
            ForEach-Object { $_.FullName.Substring($repoRoot.Length + 1).Replace('\', '/') }
        @($withSwitcher) | Should -BeNullOrEmpty
    }
}

Describe 'Ausbildungsinhalte unter training' -Skip:(-not $hasTraining) {
    BeforeAll {
        function Get-TrainingFile([string]$Language) {
            $base = Join-Path $repoRoot "training/$Language"
            @(Get-ChildItem -Path $base -Recurse -File -Force | ForEach-Object { $_.FullName.Substring($base.Length + 1).Replace('\', '/') } | Sort-Object)
        }
    }

    It 'haben in de und en dieselben Dateien' {
        $german = Get-TrainingFile -Language 'de'
        $english = Get-TrainingFile -Language 'en'
        $different = @($german | Where-Object { $english -notcontains $_ } | ForEach-Object { "nur de: $_" }) +
            @($english | Where-Object { $german -notcontains $_ } | ForEach-Object { "nur en: $_" })
        $different | Should -BeNullOrEmpty
    }

    It 'haben in Zeile 3 den Sprachumschalter auf die gleichnamige Datei' {
        $wrong = foreach ($language in 'de', 'en') {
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
