#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '5.0.0' }

# Checks the documentation: links and anchors in all Markdown files outside .claude and in the
# issue forms, links to templates and the language structure. German and English exist only in
# scripts/data/<language> and training/<language>; everything else is English and has no language switch.

BeforeDiscovery {
    $repoRoot = Split-Path -Path $PSScriptRoot -Parent
    # -Force, because pwsh on Linux otherwise skips folders starting with a dot (.github). The filter uses the path
    # relative to the repository, so that a repository below a folder like .claude/worktrees does not drop out.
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
    # Middle dot of the language switch; the test file stays ASCII.
    $dot = [string][char]0x00B7
    # A line that names English and Deutsch and links one of them is a language switch.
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

    # Lines outside code blocks. A block ends only with a fence of the same character that is
    # at least as long as the opening one.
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

    # Anchors like GitHub from the rendered text: link targets and HTML tags are dropped, then lower case, only letters,
    # digits, spaces, - and _; spaces become -, duplicate headings get -1, -2 and so on.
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

    # Relative links (Markdown, references, href and src) outside code and absolute links to files in
    # this repository (blob/main, tree/main).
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

Describe 'Document <Name>' -ForEach $docFiles {
    BeforeAll {
        $links = @(Get-LinkTarget -Path $Path)
    }

    It 'links only to files and folders that exist' {
        @($links | Where-Object { -not (Test-Path -LiteralPath $_.File) } | ForEach-Object Link) | Should -BeNullOrEmpty
    }

    It 'links only to anchors that exist in the target file' {
        @($links | Where-Object {
                $_.Anchor -and $_.File -like '*.md' -and (Test-Path -LiteralPath $_.File -PathType Leaf) -and
                (Get-Anchor -Path $_.File) -notcontains [uri]::UnescapeDataString($_.Anchor)
            } | ForEach-Object Link) | Should -BeNullOrEmpty
    }

    It 'refers only to issue and PR templates that exist' {
        $templatePattern = $repoUrl + '/(issues/new|compare/[^?\s)]*)\?(?:[^\s)#]*&)?template=([\w.-]+)'
        $missing = foreach ($match in [regex]::Matches((Get-DocText -Path $Path), $templatePattern)) {
            $folder = if ($match.Groups[1].Value -eq 'issues/new') { '.github/ISSUE_TEMPLATE' } else { '.github/PULL_REQUEST_TEMPLATE' }
            if (-not (Test-Path -LiteralPath (Join-Path (Join-Path $repoRoot $folder) $match.Groups[2].Value))) { $match.Value }
        }
        @($missing) | Should -BeNullOrEmpty
    }
}

Describe 'Language structure' {
    It 'has language folders and files only under scripts/data and training' {
        $found = Get-ChildItem -LiteralPath $repoRoot -Force | Where-Object { $_.Name -notin '.git', '.vs', '.vscode', '.claude' } |
            ForEach-Object { $_; if ($_.PSIsContainer) { Get-ChildItem -LiteralPath $_.FullName -Recurse -Force } } |
            Where-Object { $_.Name -match $(if ($_.PSIsContainer) { '^(de|en)([-_][a-z]{2})?$' } else { '\.(de|en)\.md$' }) } |
            ForEach-Object { Get-RelativePath -FullName $_.FullName } |
            Where-Object { $_ -notmatch '^(scripts/data|training)/(de|en)(/|$)' }
        @($found) | Should -BeNullOrEmpty
    }

    It 'has language switches only under training/de and training/en' {
        $withSwitcher = Get-DocFile | Where-Object {
            (Get-RelativePath -FullName $_.FullName) -notmatch '^training/(de|en)/' -and
            ((Get-ProseLine -Path $_.FullName) -join "`n") -match $switcherPattern
        } | ForEach-Object { Get-RelativePath -FullName $_.FullName }
        @($withSwitcher) | Should -BeNullOrEmpty
    }
}

Describe 'Training content under training' -Skip:(-not $hasTraining) {
    BeforeAll {
        function Get-TrainingFile([string]$Language) {
            $base = Join-Path $repoRoot "training/$Language"
            if (Test-Path -LiteralPath $base) {
                Get-ChildItem -LiteralPath $base -Recurse -File -Force | ForEach-Object { $_.FullName.Substring($base.Length + 1).Replace('\', '/') } | Sort-Object
            }
        }
    }

    It 'contains exactly the language folders de and en' {
        $entries = @(Get-ChildItem -LiteralPath (Join-Path $repoRoot 'training') -Force | ForEach-Object Name)
        $problems = @($languages | Where-Object { $entries -notcontains $_ } | ForEach-Object { "missing: training/$_" }) +
            @($entries | Where-Object { $languages -notcontains $_ } | ForEach-Object { "extra: training/$_" })
        $problems | Should -BeNullOrEmpty
    }

    It 'has the same files in de and en' {
        $german = @(Get-TrainingFile -Language 'de')
        $english = @(Get-TrainingFile -Language 'en')
        $different = @($german | Where-Object { $english -notcontains $_ } | ForEach-Object { "only de: $_" }) +
            @($english | Where-Object { $german -notcontains $_ } | ForEach-Object { "only en: $_" })
        $different | Should -BeNullOrEmpty
    }

    It 'has the language switch to the file of the same name in line 3' {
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
