#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '5.0.0' }
#Requires -Modules PSScriptAnalyzer

BeforeDiscovery {
    $repoRoot = Split-Path -Path $PSScriptRoot -Parent
    $scriptFiles = Get-ChildItem -Path (Join-Path $repoRoot 'scripts') -Filter '*.ps1' | ForEach-Object {
        @{ Name = $_.Name; Path = $_.FullName }
    }
    $toolFiles = Get-ChildItem -Path (Join-Path $repoRoot 'tools') -Filter '*.ps1' -Recurse | ForEach-Object {
        @{ Name = $_.Name; Path = $_.FullName }
    }
    # Lab data per language under scripts/data/<language>.
    $languages = @(@{ Language = 'de' }, @{ Language = 'en' })
    # Raster graphics (System.Drawing) exist only on Windows.
    $isWindowsHost = [Environment]::OSVersion.Platform -eq [PlatformID]::Win32NT
}

BeforeAll {
    $repoRoot = Split-Path -Path $PSScriptRoot -Parent
    $labUsers = Import-PowerShellDataFile -Path (Join-Path -Path $repoRoot -ChildPath 'scripts/data/de/LabUsers.psd1')
    $fileServer = Import-PowerShellDataFile -Path (Join-Path -Path $repoRoot -ChildPath 'scripts/data/de/FileServer.psd1')
    $templateText = Get-Content -Path (Join-Path $repoRoot 'azuredeploy.json') -Raw
    # ConvertFrom-Json -Depth exists only from PowerShell 6; Windows PowerShell 5.1 has no depth limit.
    $template = if ($PSVersionTable.PSVersion.Major -ge 6) { $templateText | ConvertFrom-Json -Depth 100 } else { $templateText | ConvertFrom-Json }
    # Fictional phone numbers only: German Bundesnetzagentur (media productions, Mitteilung 148/2021), English Ofcom
    # (drama numbers for TV and radio). Real lines must appear neither in the address book nor in documents.
    # Approved verbs: "Build" is known only from PowerShell 6. The run under pwsh 7 still checks the verbs.
    $analyzerExclude = if ($PSVersionTable.PSVersion.Major -lt 6) { @('PSUseApprovedVerbs') } else { @() }
    $phonePattern = @{
        de = @{ Fixed = '^\+49 (30 23125|40 66969)-\d{3}$'; Mobile = '^\+49 171 39200\d{2}$'; Source = 'Bundesnetzagentur: Berlin 030 23125, Hamburg 040 66969, Mobil 0171 39200' }
        en = @{ Fixed = '^\+44 (20 7946 0|161 496 0)\d{3}$'; Mobile = '^\+44 7700 900\d{3}$'; Source = 'Ofcom: London 020 7946 0, Manchester 0161 496 0, Mobil 07700 900' }
    }
}

Describe 'Script <Name>' -ForEach $scriptFiles {
    It 'parses without errors' {
        $tokens = $null
        $errors = $null
        [System.Management.Automation.Language.Parser]::ParseFile($Path, [ref]$tokens, [ref]$errors) | Out-Null
        $errors | Should -BeNullOrEmpty
    }

    It 'contains only ASCII characters (Run Command / Windows PowerShell 5.1 reads UTF-8 without BOM as ANSI)' {
        $bytes = [IO.File]::ReadAllBytes($Path)
        ($bytes | Where-Object { $_ -gt 127 }) | Should -BeNullOrEmpty
    }

    It 'has no PSScriptAnalyzer findings' {
        $settings = Join-Path (Split-Path -Path $PSScriptRoot -Parent) 'PSScriptAnalyzerSettings.psd1'
        Invoke-ScriptAnalyzer -Path $Path -Settings $settings | Where-Object { $analyzerExclude -notcontains $_.RuleName } | Should -BeNullOrEmpty
    }

    It 'ends with an explicit exit code' {
        (Get-Content -Path $Path -Raw) | Should -Match 'exit 0'
    }
}

Describe 'Tool <Name>' -ForEach $toolFiles {
    It 'contains only ASCII characters (check scripts run by Run Command under Windows PowerShell 5.1)' {
        ([IO.File]::ReadAllBytes($Path) | Where-Object { $_ -gt 127 }) | Should -BeNullOrEmpty
    }

    It 'parses without errors' {
        $errors = $null
        [System.Management.Automation.Language.Parser]::ParseFile($Path, [ref]$null, [ref]$errors) | Out-Null
        $errors | Should -BeNullOrEmpty
    }

    It 'has no PSScriptAnalyzer findings' {
        $settings = Join-Path (Split-Path -Path $PSScriptRoot -Parent) 'PSScriptAnalyzerSettings.psd1'
        Invoke-ScriptAnalyzer -Path $Path -Settings $settings | Where-Object { $analyzerExclude -notcontains $_.RuleName } | Should -BeNullOrEmpty
    }
}

Describe 'LabUsers.psd1 (<Language>)' -ForEach $languages {
    BeforeAll {
        $labUsers = Import-PowerShellDataFile -Path (Join-Path -Path $repoRoot -ChildPath "scripts/data/$Language/LabUsers.psd1")
    }

    It 'contains 28 lab users, among them the 16 Microsoft demo personas with their demo tenant accounts' {
        $labUsers.Users.Count | Should -Be 28
        $personas = 'Adele Vance', 'Alex Wilber', 'Diego Siciliani', 'Grady Archie', 'Henrietta Mueller', 'Isaiah Langer', 'Johanna Lorenz', 'Joni Sherman',
        'Lee Gu', 'Lidia Holloway', 'Lynne Robbins', 'Megan Bowen', 'Miriam Graham', 'Nestor Wilke', 'Patti Fernandez', 'Pradeep Gupta'
        foreach ($persona in $personas) {
            $given, $surname = $persona -split ' ', 2
            $user = $labUsers.Users | Where-Object { $_.GivenName -eq $given -and $_.Surname -eq $surname }
            $user | Should -Not -BeNullOrEmpty -Because "$persona missing"
            # Account as in the M365 demo tenant: first name plus initial of the last name.
            $user.SamAccountName | Should -BeExactly ($given + $surname.Substring(0, 1))
        }
    }

    It 'has unique SamAccountNames with at most 20 characters' {
        $names = $labUsers.Users.SamAccountName
        ($names | Select-Object -Unique).Count | Should -Be $names.Count
        $names | ForEach-Object { $_.Length | Should -BeLessOrEqual 20 }
    }

    It 'has all mandatory attributes and a site with an address for every user' {
        $required = 'SamAccountName', 'GivenName', 'Surname', 'Site', 'Office', 'Title', 'OfficePhone', 'MobilePhone'
        foreach ($user in $labUsers.Users) {
            foreach ($key in $required) {
                $user[$key] | Should -Not -BeNullOrEmpty -Because "$($user.SamAccountName) needs $key"
            }
            $labUsers.Sites.Keys | Should -Contain $user.Site -Because "$($user.SamAccountName) refers to site $($user.Site)"
        }
        @($labUsers.Sites.Keys | Sort-Object) | Should -Be @('Branch', 'HQ')
        foreach ($site in $labUsers.Sites.GetEnumerator()) {
            foreach ($key in 'OrganizationalUnit', 'StreetAddress', 'City', 'PostalCode', 'Fax') {
                $site.Value[$key] | Should -Not -BeNullOrEmpty -Because "site $($site.Key) needs $key"
            }
        }
        # The client OU belongs to the head office (Initialize-LabClient, Move-LabClientComputer).
        $labUsers.ClientOrganizationalUnit | Should -Be ($labUsers.Sites.HQ.OrganizationalUnit -replace '^OU=Users,', 'OU=Computers,')
    }

    It 'names company and country for the AD attributes company, c, co and countryCode' {
        $labUsers.Company | Should -Not -BeNullOrEmpty
        $labUsers.Country.Code | Should -Match '^[A-Z]{2}$'
        $labUsers.Country.Name | Should -Not -BeNullOrEmpty
        $labUsers.Country.Number | Should -BeOfType [int]
    }

    It 'uses only fictional phone numbers for media productions' {
        $pattern = $phonePattern[$Language]
        $numbers = @($labUsers.Users.OfficePhone) + @($labUsers.Users.MobilePhone)
        ($numbers | Select-Object -Unique).Count | Should -Be $numbers.Count
        foreach ($user in $labUsers.Users) {
            $user.OfficePhone | Should -Match $pattern.Fixed -Because "$($user.SamAccountName) needs a landline number ($($pattern.Source))"
            $user.MobilePhone | Should -Match $pattern.Mobile -Because "$($user.SamAccountName) needs a mobile number ($($pattern.Source))"
        }
        foreach ($site in $labUsers.Sites.GetEnumerator()) {
            $site.Value.Fax | Should -Match $pattern.Fixed -Because "site $($site.Key) needs a fax number"
        }
        foreach ($contact in $labUsers.Contacts) {
            foreach ($number in $contact.Phone, $contact.Fax) {
                $number | Should -Match $pattern.Fixed -Because "contact $($contact.Alias) needs phone and fax from the fictional ranges"
            }
        }
    }

    It 'creates every user OU in the OU list' {
        foreach ($site in $labUsers.Sites.Values) {
            $labUsers.OrganizationalUnits | Should -Contain $site.OrganizationalUnit
        }
    }

    It 'refers only to existing users for managers' {
        $names = $labUsers.Users.SamAccountName
        foreach ($entry in $labUsers.Managers.GetEnumerator()) {
            $names | Should -Contain $entry.Key
            $names | Should -Contain $entry.Value
            $entry.Value | Should -Not -Be $entry.Key
        }
    }

    It 'has valid, unique aliases for all sample recipients' {
        $recipients = @($labUsers.DistributionGroups) + @($labUsers.SharedMailboxes) + @($labUsers.RoomMailboxes) + @($labUsers.Contacts)
        $aliases = $recipients.Alias
        ($aliases | Select-Object -Unique).Count | Should -Be $aliases.Count
        foreach ($alias in $aliases) {
            # The alias is also the SamAccountName (max. 20 characters) and part of the address.
            $alias | Should -Match '^[a-z0-9-]{1,20}$'
            $labUsers.Users.SamAccountName | Should -Not -Contain $alias
        }
        foreach ($recipient in $recipients) {
            $labUsers.OrganizationalUnits | Should -Contain $recipient.OrganizationalUnit
        }
    }

    It 'refers only to existing users for members and permissions' {
        $names = $labUsers.Users.SamAccountName
        $references = @($labUsers.DistributionGroups.Members) + @($labUsers.SharedMailboxes.FullAccess) + @($labUsers.SharedMailboxes.SendAs)
        $references | Should -Not -BeNullOrEmpty
        foreach ($reference in $references) {
            $names | Should -Contain $reference
        }
    }

    It 'has an existing target OU for the client' {
        $labUsers.OrganizationalUnits | Should -Contain $labUsers.ClientOrganizationalUnit
    }

    It 'uses only reserved example domains for external contacts' {
        foreach ($contact in $labUsers.Contacts) {
            $contact.ExternalEmailAddress | Should -Match '@([a-z0-9-]+\.)*example\.(com|org|net)$'
        }
    }

    It 'lists parent OUs before child OUs' {
        $seen = @()
        foreach ($ou in $labUsers.OrganizationalUnits) {
            $parts = $ou -split ',', 2
            if ($parts.Count -gt 1) {
                $seen | Should -Contain $parts[1] -Because "$ou needs $($parts[1]) first"
            }
            $seen += $ou
        }
    }
}

Describe 'FileServer.psd1 (<Language>)' -ForEach $languages {
    BeforeAll {
        $labUsers = Import-PowerShellDataFile -Path (Join-Path -Path $repoRoot -ChildPath "scripts/data/$Language/LabUsers.psd1")
        $fileServer = Import-PowerShellDataFile -Path (Join-Path -Path $repoRoot -ChildPath "scripts/data/$Language/FileServer.psd1")
        $groupNames = @($fileServer.GlobalGroups.Name)
        $folderPaths = @($fileServer.Folders.Path)
        $specialPrincipals = '@DomainUsers', '@Everyone', '@AuthenticatedUsers'
    }

    It 'has unique global groups with members from LabUsers.psd1' {
        ($groupNames | Select-Object -Unique).Count | Should -Be $groupNames.Count
        foreach ($group in $fileServer.GlobalGroups) {
            $group.Name | Should -Match '^GG-[A-Za-z-]+$'
            $labUsers.OrganizationalUnits | Should -Contain $group.OrganizationalUnit
            foreach ($member in $group.Members) {
                $labUsers.Users.SamAccountName | Should -Contain $member -Because "$($group.Name) refers to $member"
            }
        }
        $labUsers.OrganizationalUnits | Should -Contain $fileServer.DomainLocalGroupOrganizationalUnit
    }

    It 'lists every folder once and parent folders before child folders' {
        ($folderPaths | Select-Object -Unique).Count | Should -Be $folderPaths.Count
        $seen = @()
        foreach ($path in $folderPaths) {
            if ($path -match '\\') {
                # Not Split-Path: on Linux (CI) the backslash is no path separator.
                $seen | Should -Contain $path.Substring(0, $path.LastIndexOf('\')) -Because "$path needs the parent folder first"
            }
            $seen += $path
        }
    }

    It 'grants permissions only to known groups and special principals (AGDLP: no users in the target state)' {
        foreach ($folder in $fileServer.Folders) {
            foreach ($principal in @($folder.Modify) + @($folder.Read) + @($folder.List) | Where-Object { $_ }) {
                ($groupNames + $specialPrincipals) | Should -Contain $principal -Because "$($folder.Path) uses $principal"
            }
            if ($folder.Stem) {
                # DL-FS-<Stem>-M is the longest name, SamAccountName may have at most 64 characters.
                ('DL-FS-{0}-M' -f $folder.Stem).Length | Should -BeLessOrEqual 64
            }
        }
        $stems = @($fileServer.Folders | Where-Object { $_.Stem } | ForEach-Object Stem)
        ($stems | Select-Object -Unique).Count | Should -Be $stems.Count
    }

    It 'shares only folders that are defined as protected roots' {
        $shareNames = @($fileServer.Shares.Name)
        ($shareNames | Select-Object -Unique).Count | Should -Be $shareNames.Count
        foreach ($share in $fileServer.Shares) {
            $root = $fileServer.Folders | Where-Object Path -EQ $share.Path
            $root | Should -Not -BeNullOrEmpty -Because "share $($share.Name) needs a folder"
            $root.Protected | Should -BeTrue -Because "share $($share.Name) must not inherit permissions from F:\"
        }
        ($fileServer.Shares | Where-Object Name -EQ $fileServer.HomeFolders.Share).Path | Should -Be $fileServer.HomeFolders.Path
    }

    It 'labels the data drive and the domain local groups' {
        $fileServer.VolumeLabel | Should -Not -BeNullOrEmpty
        foreach ($suffix in 'M', 'R') {
            # {0} = server, {1} = folder path (Initialize-LabGroup).
            $fileServer.DomainLocalGroupDescription[$suffix] | Should -Match '\{0\}.*\{1\}'
        }
    }

    It 'defines legacy issues with valid targets' {
        $fileServer.Legacy | Should -Not -BeNullOrEmpty
        foreach ($item in $fileServer.Legacy) {
            $item.Type | Should -BeIn @('UserAce', 'BrokenInheritance', 'OrphanedSid', 'OwnerOnly', 'EveryoneFull')
            $paths = @($item.Path) + @($item.Paths) + @($item.SampleSource) | Where-Object { $_ }
            foreach ($path in $paths) {
                # Every path is below a share root from the folder list.
                $folderPaths | Should -Contain ($path -split '\\')[0]
            }
            if ($item.Type -in 'UserAce', 'OwnerOnly') {
                $labUsers.Users.SamAccountName | Should -Contain $item.Principal
            }
            if ($item.Type -eq 'OrphanedSid') {
                $labUsers.Users.SamAccountName | Should -Not -Contain $item.SamAccountName -Because 'the intern is deleted and must not be a lab user'
                $labUsers.OrganizationalUnits | Should -Contain $item.OrganizationalUnit
                $item.Description | Should -Not -BeNullOrEmpty
                $item.DocumentsFolder | Should -Not -BeNullOrEmpty
            }
            if ($item.Type -eq 'EveryoneFull') {
                $fileServer.Shares.Name | Should -Contain $item.Share
            }
        }
    }
}

Describe 'Lab data German and English built the same way' {
    BeforeAll {
        $data = @{}
        foreach ($language in 'de', 'en') {
            $data[$language] = @{
                Users      = Import-PowerShellDataFile -Path (Join-Path -Path $repoRoot -ChildPath "scripts/data/$language/LabUsers.psd1")
                FileServer = Import-PowerShellDataFile -Path (Join-Path -Path $repoRoot -ChildPath "scripts/data/$language/FileServer.psd1")
            }
        }
    }

    It 'has the same keys and counts in LabUsers.psd1' {
        @($data.de.Users.Keys | Sort-Object) | Should -Be @($data.en.Users.Keys | Sort-Object)
        foreach ($key in 'OrganizationalUnits', 'Users', 'DistributionGroups', 'SharedMailboxes', 'RoomMailboxes', 'Contacts') {
            @($data.en.Users[$key]).Count | Should -Be @($data.de.Users[$key]).Count -Because "$key needs as many entries in both languages"
        }
        $data.en.Users.Managers.Count | Should -Be $data.de.Users.Managers.Count
    }

    It 'has the same personas with the same accounts' {
        $personas = { param($d) @($d.Users.Users | Where-Object { $_.SamAccountName -ceq ($_.GivenName + $_.Surname.Substring(0, 1)) } | ForEach-Object { '{0}|{1}|{2}' -f $_.SamAccountName, $_.GivenName, $_.Surname } | Sort-Object) }
        $de = & $personas $data.de
        $de.Count | Should -Be 16
        & $personas $data.en | Should -Be $de
    }

    It 'has the same structure in FileServer.psd1 (groups, folders, shares, legacy issues)' {
        @($data.de.FileServer.Keys | Sort-Object) | Should -Be @($data.en.FileServer.Keys | Sort-Object)
        foreach ($key in 'GlobalGroups', 'Folders', 'Shares') {
            @($data.en.FileServer[$key]).Count | Should -Be @($data.de.FileServer[$key]).Count -Because "$key needs as many entries in both languages"
        }
        @($data.en.FileServer.Legacy.Type) | Should -Be @($data.de.FileServer.Legacy.Type)
        @($data.en.FileServer.Folders | Where-Object { $_.Stem }).Count | Should -Be @($data.de.FileServer.Folders | Where-Object { $_.Stem }).Count
    }
}

Describe 'azuredeploy.json' {
    It 'contains no deprecated or removed components' {
        $templateText | Should -Not -Match '"type":\s*"DSC"'                # DSC extension
        $templateText | Should -Not -Match 'Microsoft\.Azure\.Diagnostics'  # WAD
        $templateText | Should -Not -Match 'CustomScriptExtension'
        $templateText | Should -Not -Match 'raw\.githubusercontent\.com'
        $templateText | Should -Not -Match 'dns\.hosting\.portal\.azure\.net'
        $templateText | Should -Not -Match 'Microsoft\.Storage/storageAccounts'
    }

    It 'contains no Basic public IP' {
        $templateText | Should -Match '"name": "Standard"'
        $templateText | Should -Not -Match '"publicIPAllocationMethod": "Dynamic"'
    }

    It 'contains no NSG rule with any source' {
        # Literal JSON and, for conditional rules, the ARM expression createObject('sourceAddressPrefix', '*').
        $templateText | Should -Not -Match '"sourceAddressPrefix": "\*"'
        $templateText | Should -Not -Match "'sourceAddressPrefix', '\*'"
        $templateText | Should -Match "'sourceAddressPrefix', parameters\('allowedRdpSourcePrefix'\)"
    }

    It 'uses Windows Server 2025 for all VMs' {
        $skus = [regex]::Matches($templateText, '"sku": "([^"]+datacenter[^"]*)"') | ForEach-Object { $_.Groups[1].Value }
        $skus | Should -Not -BeNullOrEmpty
        $skus | ForEach-Object { $_ | Should -BeLike '2025-datacenter*' }
    }

    It 'uses azadmin as the default administrator' {
        $template.parameters.adminUsername.defaultValue | Should -Be 'azadmin'
    }

    It 'declares passwords as securestring' {
        $template.parameters.adminPassword.type | Should -Be 'securestring'
        $template.parameters.labUserPassword.type | Should -Be 'securestring'
    }

    It 'requires its own password for the lab users (no fallback to the admin password)' {
        $template.parameters.labUserPassword.PSObject.Properties.Name | Should -Not -Contain 'defaultValue'
    }

    It 'requires zone and resource group of the parent DNS zone as input (no default value)' {
        $template.parameters.parentDnsZoneName.PSObject.Properties.Name | Should -Not -Contain 'defaultValue'
        $template.parameters.parentDnsZoneResourceGroup.PSObject.Properties.Name | Should -Not -Contain 'defaultValue'
    }

    It 'requires a shutdown time (default 1900, empty not allowed)' {
        $template.parameters.autoShutdownTime.defaultValue | Should -Be '1900'
        $template.parameters.autoShutdownTime.minLength | Should -Be 4
        $template.parameters.autoShutdownTime.maxLength | Should -Be 4
    }

    It 'checks initials, RDP source and shutdown time with fail() before the deployment' {
        # Bicep has no pattern for parameters. main.bicep checks in variables with fail(); these replace the
        # parameters everywhere, otherwise unchecked initials, an open RDP source or a wrong time get through.
        $template.variables.letters | Should -BeExactly 'abcdefghijklmnopqrstuvwxyz'
        $template.variables.traineeInput | Should -BeExactly "[toLower(parameters('trainee'))]"
        $template.variables.traineeIsLetters | Should -Match 'contains\(variables\(''letters''\), substring\(variables\(''traineeInput''\)'
        $template.variables.traineeLower | Should -Match '^\[if\(variables\(''traineeIsLetters''\), variables\(''traineeInput''\), fail\('
        $template.variables.traineeUpper | Should -BeExactly "[toUpper(variables('traineeLower'))]"
        $template.variables.rdpSourceInput | Should -BeExactly "[trim(parameters('allowedRdpSourcePrefix'))]"
        @($template.variables.openSources) | Should -Be @('*', 'any', 'internet')
        $template.variables.rdpSourceIsOpen | Should -Match 'contains\(variables\(''openSources''\), toLower\(variables\(''rdpSourceInput''\)\)\)'
        $template.variables.rdpSourceIsOpen | Should -Match 'contains\(createArray\(''0'', ''00''\), last\(split\(variables\(''rdpSourceInput''\), ''/''\)\)\)'
        $template.variables.rdpSourcePrefix | Should -Match '^\[if\(variables\(''rdpSourceIsOpen''\), fail\(.*\), variables\(''rdpSourceInput''\)\)\]$'
        $template.variables.shutdownIsTime | Should -Match 'less\(int\(substring\(parameters\(''autoShutdownTime''\), 0, 2\)\), 24\)'
        $template.variables.shutdownIsTime | Should -Match 'less\(int\(substring\(parameters\(''autoShutdownTime''\), 2, 2\)\), 60\)'
        $template.variables.shutdownTime | Should -Match '^\[if\(variables\(''shutdownIsTime''\), parameters\(''autoShutdownTime''\), fail\('

        function Get-StringLeaf {
            param($Value)
            if ($null -eq $Value) { return }
            if ($Value -is [string]) { $Value }
            elseif ($Value -is [System.Management.Automation.PSCustomObject]) { foreach ($p in $Value.PSObject.Properties) { Get-StringLeaf $p.Value } }
            elseif ($Value -is [System.Collections.IEnumerable]) { foreach ($v in $Value) { Get-StringLeaf $v } }
        }
        # Outer level: variables, outputs and all resources without the inner template of the modules (own parameters).
        $usage = @(foreach ($p in $template.variables.PSObject.Properties) { foreach ($s in Get-StringLeaf $p.Value) { [pscustomobject]@{ Location = "variables.$($p.Name)"; Text = $s } } })
        $usage += @(foreach ($s in Get-StringLeaf $template.outputs) { [pscustomobject]@{ Location = 'output'; Text = $s } })
        foreach ($r in $template.resources) {
            foreach ($p in $r.PSObject.Properties) {
                $values = if ($p.Name -eq 'properties') { $p.Value.PSObject.Properties | Where-Object Name -NE 'template' | ForEach-Object { $_.Value } } else { $p.Value }
                $usage += @(foreach ($s in Get-StringLeaf $values) { [pscustomobject]@{ Location = 'resource'; Text = $s } })
            }
        }
        # Cross-check: the checked values arrive in the module parameters.
        foreach ($checked in 'rdpSourcePrefix', 'shutdownTime') {
            @($usage | Where-Object { $_.Location -eq 'resource' -and $_.Text -match "variables\('$checked'\)" }).Count | Should -BeGreaterThan 0 -Because "$checked is used"
        }
        $checks = [ordered]@{
            trainee                = @('variables.traineeInput')
            allowedRdpSourcePrefix = @('variables.rdpSourceInput')
            autoShutdownTime       = 'variables.shutdownIsDigits', 'variables.shutdownIsTime', 'variables.shutdownTime'
        }
        foreach ($name in $checks.Keys) {
            $found = @($usage | Where-Object { $_.Text -match "parameters\('$name'\)" } | ForEach-Object { $_.Location } | Sort-Object -Unique)
            $found | Should -Be @($checks[$name] | Sort-Object) -Because "$name may only appear in its check"
        }
    }

    It 'uses the reserved suffix .internal for the AD domain' {
        # .intern is not reserved; ICANN reserved .internal for private networks in 2024.
        $template.variables.adDomainName | Should -BeExactly "[format('{0}.internal', variables('traineeLower'))]"
        # Test-LabDeployment reads the domain from the deployment instead of building it itself.
        $tool = Get-Content -Path (Join-Path $repoRoot 'tools/Test-LabDeployment.ps1') -Raw
        $tool | Should -Not -Match '\.intern"'
        $tool | Should -Match 'parameters\.domainName\.value'
    }

    It 'offers the time zone of the shutdown time as a choice (default W. Europe)' {
        $timeZone = $template.parameters.autoShutdownTimeZone
        $timeZone.defaultValue | Should -Be 'W. Europe Standard Time'
        $timeZone.allowedValues | Should -Contain $timeZone.defaultValue
        $timeZone.allowedValues | Should -Contain 'UTC'
        $timeZone.allowedValues | Should -Contain 'GMT Standard Time'
    }

    It 'allows only valid Windows time zone IDs for the shutdown time' -Skip:(-not $isWindowsHost) {
        foreach ($id in $template.parameters.autoShutdownTimeZone.allowedValues) {
            { [TimeZoneInfo]::FindSystemTimeZoneById($id) } | Should -Not -Throw -Because $id
        }
    }

    It 'separates SMTP from HTTP/HTTPS in the NSG' {
        $templateText | Should -Match "'name', 'Allow-Exchange-Web'"
        $templateText | Should -Match "'name', 'Allow-Exchange-SMTP'"
        $templateText | Should -Not -Match 'Allow-Exchange-Published'
    }

    It 'passes the maintenance script to the Exchange installation' {
        $templateText | Should -Match 'MaintenanceScriptB64'
    }

    It 'deploys a Windows 11 client with Multitenant Hosting Rights by default' {
        $template.parameters.deployClient.defaultValue | Should -BeTrue
        $template.parameters.clientImageSku.defaultValue | Should -BeLike 'win11-*'
        $templateText | Should -Match '"publisher": "MicrosoftWindowsDesktop"'
        $templateText | Should -Match '"offer": "windows-11"'
        $templateText | Should -Match '"licenseType": "Windows_Client"'
    }

    It 'deploys Remote Desktop Manager on the client by default' {
        $template.parameters.clientRemoteDesktopManager.defaultValue | Should -BeTrue
        $clientModule = ($template.resources | Where-Object name -EQ 'client').properties.template
        $prepare = $clientModule.resources | Where-Object { $_.type -eq 'Microsoft.Compute/virtualMachines/runCommands' -and $_.name -match 'Initialize-LabClient' }
        # The parameter list is an ARM expression (concat), WingetPackages is appended only when needed.
        ($prepare.properties.parameters | ConvertTo-Json -Depth 20) | Should -Match '(["'']|\\u0027)RemoteDesktopManager(["'']|\\u0027)'
    }

    It 'installs winget packages on the client, not on the Exchange server' {
        $template.parameters.clientWingetPackages.defaultValue | Should -Contain 'Microsoft.VisualStudioCode'
        $template.parameters.PSObject.Properties.Name | Should -Not -Contain 'wingetPackages'
        $clientModule = ($template.resources | Where-Object name -EQ 'client').properties.template
        $prepare = $clientModule.resources | Where-Object { $_.type -eq 'Microsoft.Compute/virtualMachines/runCommands' -and $_.name -match 'Initialize-LabClient' }
        ($prepare.properties.parameters | ConvertTo-Json -Depth 20) | Should -Match '(["'']|\\u0027)WingetPackages(["'']|\\u0027)'
        $exchangeModule = ($template.resources | Where-Object name -EQ 'exchange-server').properties.template
        $initialize = $exchangeModule.resources | Where-Object { $_.type -eq 'Microsoft.Compute/virtualMachines/runCommands' -and $_.name -match 'Initialize-ExchangeServer' }
        $initialize | Should -Not -BeNullOrEmpty
        ($initialize.properties.parameters | ConvertTo-Json -Depth 20) | Should -Not -Match 'WingetPackages'
    }

    It 'passes the admin password for the RDM connections to Complete-LabClient only protected' {
        $join = $template.resources | Where-Object name -EQ 'client-join'
        $join.properties.parameters.PSObject.Properties.Name | Should -Contain 'dcComputerName'
        $join.properties.parameters.PSObject.Properties.Name | Should -Contain 'exchangeComputerName'
        $join.properties.parameters.PSObject.Properties.Name | Should -Contain 'secondDcComputerName'
        $complete = $join.properties.template.resources | Where-Object { $_.type -eq 'Microsoft.Compute/virtualMachines/runCommands' -and $_.name -match 'Complete-LabClient' }
        $complete.properties.protectedParameters.name | Should -Contain 'AdminPasswordB64'
        ($complete.properties.parameters | ConvertTo-Json -Depth 20) | Should -Not -Match 'adminPassword'
    }

    It 'selects the language of the lab data (default German)' {
        $template.parameters.labLanguage.allowedValues | Should -Be @('de', 'en')
        $template.parameters.labLanguage.defaultValue | Should -Be 'de'
    }

    It 'passes the lab language to <Script> in the module <Module>' -ForEach @(
        @{ Module = 'domain-controller'; Script = 'Install-DomainController' }
        @{ Module = 'exchange-server'; Script = 'Initialize-ExchangeServer' }
        @{ Module = 'exchange-install'; Script = 'Install-ExchangeServer' }
        @{ Module = 'client'; Script = 'Initialize-LabClient' }
        @{ Module = 'client-join'; Script = 'Complete-LabClient' }
        @{ Module = 'file-server'; Script = 'Initialize-FileServer' }
        @{ Module = 'file-server-join'; Script = 'Complete-FileServer' }
    ) {
        $deployment = $template.resources | Where-Object name -EQ $Module
        $deployment.properties.parameters.labLanguage.value | Should -Be "[parameters('labLanguage')]"
        $runCommand = $deployment.properties.template.resources | Where-Object { $_.type -eq 'Microsoft.Compute/virtualMachines/runCommands' -and $_.name -match "'$Script'" }
        $runCommand | Should -Not -BeNullOrEmpty
        # Windows PowerShell 5.1 escapes ' in ConvertTo-Json as '.
        ($runCommand.properties.parameters | ConvertTo-Json -Depth 20) | Should -Match '(["'']|\\u0027)LabLanguage(["'']|\\u0027)'
    }

    It 'keeps the Base64 parameters of every Run Command below the Windows command line limit' {
        # Run Commands pass parameters on the command line (max. 32,767 characters). Above that PowerShell does
        # not start (exit 1 without output, test deployment 2026-11-26). Reserve for path and the other parameters.
        $b64 = { param([string[]] $Files) ($Files | ForEach-Object { [Convert]::ToBase64String([IO.File]::ReadAllBytes((Join-Path $repoRoot $_))).Length } | Measure-Object -Sum).Sum }
        $largest = { param([string] $Name) @('de', 'en' | ForEach-Object { & $b64 "scripts/data/$_/$Name" }) | Sort-Object -Descending | Select-Object -First 1 }
        (& $b64 'scripts/Update-LabServer.ps1', 'scripts/Invoke-LabMaintenance.ps1') | Should -BeLessThan 31000 -Because 'Install-ExchangeServer'
        ((& $largest 'LabUsers.psd1') + (& $largest 'FileServer.psd1')) | Should -BeLessThan 28000 -Because 'Initialize-FileServer (Prepare); reserve for further growth (Sites instead of an address per user)'
        (& $b64 'scripts/Update-LabServer.ps1', 'scripts/Resize-FileServer.ps1') | Should -BeLessThan 31000 -Because 'Complete-FileServer'
        # LabUsers.psd1 therefore reaches Exchange through the userData of the VM.
        $exchangeModule = ($template.resources | Where-Object name -EQ 'exchange-server').properties.template
        ($exchangeModule.resources | Where-Object type -EQ 'Microsoft.Compute/virtualMachines').properties.userData | Should -Match "labLanguage"
        $install = ($template.resources | Where-Object name -EQ 'exchange-install').properties.template.resources | Where-Object { $_.type -eq 'Microsoft.Compute/virtualMachines/runCommands' -and $_.name -match "'Install-ExchangeServer'" }
        ($install.properties.parameters | ConvertTo-Json -Depth 20) | Should -Not -Match 'LabUsersB64'
    }

    It 'allows only Office products with user activation' {
        $template.parameters.officeProductId.allowedValues | Should -Be @('O365ProPlusRetail', 'O365BusinessRetail')
    }

    It 'deploys the second DC only on request' {
        $template.parameters.deploySecondDc.defaultValue | Should -BeFalse
        $templateText | Should -Match 'Install-ADDSDomainController'
    }

    It 'publishes SPF and DMARC for the lab domain' {
        $templateText | Should -Match 'v=spf1 mx -all'
        $templateText | Should -Match 'v=DMARC1; p=none'
    }

    It 'deploys a file server without public IP by default' {
        $template.parameters.deployFileServer.defaultValue | Should -BeTrue
        $templateText | Should -Match 'Complete-FileServer'
        $fileServerModule = ($template.resources | Where-Object name -EQ 'file-server').properties.template
        $nic = $fileServerModule.resources | Where-Object type -EQ 'Microsoft.Network/networkInterfaces'
        $nic | Should -Not -BeNullOrEmpty
        $nic.properties.ipConfigurations[0].properties.PSObject.Properties.Name | Should -Not -Contain 'publicIPAddress'
    }

    It 'generates the sample documents before the domain join, with the corpus in the userData' {
        # 90 % of the data disk; the generator also keeps 8 % free (Test-VolumeFull).
        $template.parameters.fileServerDataPercent.defaultValue | Should -Be 90
        $template.parameters.fileServerDataPercent.maxValue | Should -Be 90
        $fileServerModule = ($template.resources | Where-Object name -EQ 'file-server').properties.template
        $sampleRun = $fileServerModule.resources | Where-Object { $_.type -eq 'Microsoft.Compute/virtualMachines/runCommands' -and $_.name -match 'New-SampleDocuments' }
        $sampleRun.properties.parameters.name | Should -Contain 'TargetPercent'
        $vm = $fileServerModule.resources | Where-Object type -EQ 'Microsoft.Compute/virtualMachines'
        # One corpus package per language (the block sample documents checks the size), selected by labLanguage.
        $vm.properties.userData | Should -Match "^\[if\(equals\(parameters\('labLanguage'\), 'en'\)"
        $vm.properties.storageProfile.dataDisks[0].diskSizeGB | Should -Not -BeNullOrEmpty
        $fileServerModule.parameters.dataDiskSizeGB.defaultValue | Should -Be 256
        $generator = $fileServerModule.resources | Where-Object { $_.type -eq 'Microsoft.Compute/virtualMachines/runCommands' -and $_.name -match 'New-SampleDocuments' }
        $generator | Should -Not -BeNullOrEmpty
        ($generator.dependsOn -join ' ') | Should -Match 'Initialize-FileServer'
        $generator.properties.treatFailureAsDeploymentFailure | Should -BeTrue
        # The restart of the join would abort the generation: join only after the module file-server.
        $join = $template.resources | Where-Object name -EQ 'file-server-join'
        ($join.dependsOn -join ' ') | Should -Match 'file-server'
    }

    It 'generates with D4s_v5 and then shrinks the file server itself to B2s_v2 (same hardware cluster)' {
        $template.parameters.fileServerVmSize.defaultValue | Should -Be 'Standard_D4s_v5'
        $template.parameters.fileServerFinalVmSize.defaultValue | Should -Be 'Standard_B2s_v2'
        # The old B-series does not run on the Dsv5 clusters, a resize while running fails there.
        $template.parameters.fileServerFinalVmSize.allowedValues | Should -Not -Contain 'Standard_B2ms'
        $template.variables.fileServerResizeTo | Should -Match "startsWith\(parameters\('fileServerVmSize'\), 'Standard_B'\)"
        $fileServerModule = ($template.resources | Where-Object name -EQ 'file-server').properties.template
        $vm = $fileServerModule.resources | Where-Object type -EQ 'Microsoft.Compute/virtualMachines'
        $vm.identity.type | Should -Be 'SystemAssigned'
        $role = $fileServerModule.resources | Where-Object type -EQ 'Microsoft.Authorization/roleAssignments'
        $role | Should -Not -BeNullOrEmpty
        $role.properties.roleDefinitionId | Should -Match 'vmContributorRoleId'
        $fileServerModule.variables.vmContributorRoleId | Should -Be '9980e02c-c2be-4d73-94e8-173b1dc7cf3c'  # Virtual Machine Contributor
        $templateText | Should -Match 'TraineeLab-FileServerResize'
        $templateText | Should -Match 'ResizeScriptB64'
    }

    It 'starts further scripts after the domain join of <_> only after its restart' -ForEach 'exchange-install', 'client-join', 'file-server-join' {
        # JsonADDomainExtension reports success before the restart, a Run Command right after it would be aborted.
        $module = ($template.resources | Where-Object name -EQ $_).properties.template
        $runCommands = @($module.resources | Where-Object type -EQ 'Microsoft.Compute/virtualMachines/runCommands')
        $afterJoin = @($runCommands | Where-Object { ($_.dependsOn -join ' ') -match "'JoinDomain'" })
        $afterJoin.Count | Should -Be 1
        $afterJoin[0].name | Should -Match 'Wait-DomainJoinReboot'
        $afterJoin[0].properties.treatFailureAsDeploymentFailure | Should -BeFalse
        @($runCommands | Where-Object { ($_.dependsOn -join ' ') -match "'Wait-DomainJoinReboot'" }).Count | Should -Be 1
    }
}

Describe 'Lab language in the scripts' {
    BeforeAll {
        $dcScript = Get-Content -Path (Join-Path $repoRoot 'scripts/Install-DomainController.ps1') -Raw
        $exchangeInstallScript = Get-Content -Path (Join-Path $repoRoot 'scripts/Install-ExchangeServer.ps1') -Raw
    }

    It 'passes LabLanguage on to the next phases (scheduled tasks)' {
        # If the parameter is missing in the argument string, the next phase runs with the default 'de'.
        [regex]::Match($dcScript, '(?s)function Register-PhaseTask \{.*?\n\}').Value | Should -Match '-LabLanguage \{\d+\}'
        [regex]::Match($exchangeInstallScript, '(?s)function Invoke-InstallTask \{.*?\n\}').Value | Should -Match '-LabLanguage \{\d+\}'
    }

    It 'names the AD sites like the site OUs in LabUsers.psd1 (<_>)' -ForEach 'de', 'en' {
        $data = Import-PowerShellDataFile -Path (Join-Path $repoRoot "scripts/data/$_/LabUsers.psd1")
        $block = [regex]::Match($dcScript, "(?m)^\s+$_ = @\{ Headquarters = '([^']+)'; Branch = '([^']+)'")
        $block.Success | Should -BeTrue
        foreach ($site in $block.Groups[1].Value, $block.Groups[2].Value) {
            $data.OrganizationalUnits | Should -Contain "OU=$site,OU=Branch"
        }
    }
}

Describe 'Second DC during the initial replication' {
    It 'runs Exchange setup against the first DC and waits for the second' {
        $script = Get-Content -Path (Join-Path $repoRoot 'scripts/Install-ExchangeServer.ps1') -Raw
        [regex]::Match($script, '(?s)function Invoke-ExchangeSetup \{.*?\n\}').Value | Should -Match '/DomainController:\$DcComputerName\.\$DomainName'
        [regex]::Match($script, '(?s)function Install-Exchange \{.*?\n\}').Value | Should -Match 'Wait-SecondDomainController'
    }

    It 'repeats icacls as long as new groups are not replicated yet' {
        $script = Get-Content -Path (Join-Path $repoRoot 'scripts/Initialize-FileServer.ps1') -Raw
        [regex]::Match($script, '(?s)function Invoke-IcaclsCommand \{.*?\n\}').Value | Should -Match '1332'
    }
}

Describe 'Remote Desktop Manager on the client' {
    BeforeAll {
        $clientScript = Get-Content -Path (Join-Path $repoRoot 'scripts/Initialize-LabClient.ps1') -Raw
        $exchangeScript = Get-Content -Path (Join-Path $repoRoot 'scripts/Initialize-ExchangeServer.ps1') -Raw
    }

    It 'uses the same PowerShell 7 pin as the Exchange server' {
        $pattern = "Url\s*=\s*'https://github\.com/PowerShell/PowerShell/releases/download/[^']+'\s+Sha256\s*=\s*'[0-9a-f]{64}'"
        $clientPin = [regex]::Match($clientScript, $pattern)
        $exchangePin = [regex]::Match($exchangeScript, $pattern)
        $clientPin.Success | Should -BeTrue
        ($clientPin.Value -replace '\s+', ' ') | Should -Be ($exchangePin.Value -replace '\s+', ' ')
    }

    It 'downloads RDM with a fixed version and SHA256 from the Devolutions CDN' {
        $clientScript | Should -Match "Url\s*=\s*'https://cdn\.devolutions\.net/download/Setup\.RemoteDesktopManager\.win-x64\.\d+\.\d+\.\d+\.\d+\.msi'\s+Sha256\s*=\s*'[0-9A-F]{64}'"
    }

    It 'checks the .NET Desktop Runtime with the SHA512 published by Microsoft' {
        $clientScript | Should -Match "Url\s*=\s*'https://builds\.dotnet\.microsoft\.com/dotnet/WindowsDesktop/10\.[^']+-win-x64\.exe'\s+Sha512\s*=\s*'[0-9a-f]{128}'"
    }

    It 'installs the RDM module in a fixed version' {
        $clientScript | Should -Match "Name\s*=\s*'Devolutions\.PowerShell'\s+Version\s*=\s*'\d+\.\d+\.\d+'"
    }

    It 'creates OWA and ECP as web entries without credentials in the default browser' {
        $helper = [regex]::Match($clientScript, "(?s)\`$RdmCreateWorkspaceScript = @'(.*?)\n'@").Groups[1].Value
        $helper | Should -Match '-Type WebBrowser'
        $helper | Should -Match 'WebBrowserUrl = \$web\.Url'
        $helper | Should -Match 'OpenEmbedded = \$false'
        $helper.Substring($helper.IndexOf('TRAINEELAB_RDM_WEB')) | Should -Not -Match 'Password|UserName'
    }

    It 'builds the OWA and ECP addresses from the public name' {
        . ([scriptblock]::Create([regex]::Match($clientScript, '(?s)function Get-ExchangeWebEntry \{.*?\n\}').Value))
        $PublicDomainName = 'k.lab.example.com'
        $entries = @(Get-ExchangeWebEntry)
        $entries.Name | Should -Be @('OWA', 'ECP')
        $entries.Url | Should -Be @("https://mail.$PublicDomainName/owa", "https://mail.$PublicDomainName/ecp")
    }
}

Describe 'winget packages on the client' {
    BeforeAll {
        $clientScript = Get-Content -Path (Join-Path $repoRoot 'scripts/Initialize-LabClient.ps1') -Raw
        $exchangeScript = Get-Content -Path (Join-Path $repoRoot 'scripts/Initialize-ExchangeServer.ps1') -Raw
        function Get-ClientFunctionText([string] $Name) { [regex]::Match($clientScript, "(?s)function $Name \{.*?\n\}").Value }
    }

    It 'uses the same Microsoft.WinGet.Client pin as the Exchange server' {
        $pattern = "\`$WinGetClientVersion\s*=\s*'(\d+\.\d+\.\d+)'"
        $clientPin = [regex]::Match($clientScript, $pattern)
        $clientPin.Success | Should -BeTrue
        $clientPin.Groups[1].Value | Should -Be ([regex]::Match($exchangeScript, $pattern).Groups[1].Value)
    }

    It 'puts helper script and package list for the SYSTEM task into a read-only folder' {
        $clientScript | Should -Match "\`$WinGetDir\s*=\s*Join-Path \`$env:ProgramData"
        Get-ClientFunctionText 'Install-WinGetTool' | Should -Match 'Initialize-ReadOnlyFolderAcl -Path \$WinGetDir'
    }

    It 'registers the update task at startup and daily, with catch-up' {
        $register = Get-ClientFunctionText 'Register-WinGetUpdateTask'
        $register | Should -Match 'New-ScheduledTaskTrigger -AtStartup'
        $register | Should -Match "New-ScheduledTaskTrigger -Daily -At '12:00'"
        $register | Should -Match '-StartWhenAvailable'
        $register | Should -Match "-UserId 'SYSTEM'"
        $register | Should -Match ' -Update '
    }

    It 'turns off the update notice of VS Code by policy' {
        Get-ClientFunctionText 'Initialize-VSCodePolicy' | Should -Match "-Name 'UpdateMode' -Value 'none'"
        Get-ClientFunctionText 'Install-WinGetTool' | Should -Match "-contains 'Microsoft\.VisualStudioCode'"
    }
}

Describe 'Sample documents (corpus, artifacts, generator) (<Language>)' -ForEach $languages {
    BeforeAll {
        $labUsersPath = Join-Path -Path $repoRoot -ChildPath "scripts/data/$Language/LabUsers.psd1"
        $labUsers = Import-PowerShellDataFile -Path $labUsersPath
        $fileServer = Import-PowerShellDataFile -Path (Join-Path -Path $repoRoot -ChildPath "scripts/data/$Language/FileServer.psd1")
        # Fictional phone numbers only; for private persons the generator also uses the other reserved ranges.
        $corpusPhone = @{
            de = @{ Find = '\+49 [\d \-]+\d'; Allowed = '^\+49 (30 23125|40 66969|221 4710|89 99998|69 90009|171 39200|176 040690)'; Foreign = '\+44 ' }
            en = @{ Find = '\+44 [\d ]+\d'; Allowed = '^\+44 (20 7946 0|161 496 0|121 496 0|113 496 0|117 496 0|7700 900)'; Foreign = '\+49 ' }
        }[$Language]
        function Expand-GzipByte([byte[]] $Bytes) {
            $packed = New-Object -TypeName System.IO.MemoryStream -ArgumentList (, $Bytes)
            $gzip = New-Object -TypeName System.IO.Compression.GZipStream -ArgumentList $packed, ([IO.Compression.CompressionMode]::Decompress)
            $plain = New-Object -TypeName System.IO.MemoryStream
            $gzip.CopyTo($plain)
            $gzip.Dispose()
            , $plain.ToArray()
        }
        $corpusDir = Join-Path $repoRoot "scripts/data/$Language/corpus"
        $corpusFiles = @(Get-ChildItem -Path $corpusDir -Filter '*.psd1' -File | Sort-Object -Property Name)
        $corpusText = ($corpusFiles | ForEach-Object { [IO.File]::ReadAllText($_.FullName) }) -join "`n"
        $company = Import-PowerShellDataFile -Path (Join-Path $corpusDir 'Company.psd1')
        $generatorPath = Join-Path $repoRoot 'scripts/New-SampleDocuments.ps1'
        $generatorText = [IO.File]::ReadAllText($generatorPath)
        $rebuild = 'run tools/Build-SampleArtifacts.ps1 and commit the artifacts'
        # Like tools/Build-SampleArtifacts.ps1: without comment lines and indentation.
        function Get-MinifiedCorpusText([string] $Path) {
            $text = [IO.File]::ReadAllText($Path).Replace("`r`n", "`n")
            (($text -split "`n") | Where-Object { $_ -notmatch '^\s*#' } | ForEach-Object { $_.TrimStart() }) -join "`n"
        }
    }

    It 'SampleCorpus.<Language>.gz fits into the userData and matches the sources' {
        $bytes = [IO.File]::ReadAllBytes((Join-Path $repoRoot "scripts/SampleCorpus.$Language.gz"))
        [Convert]::ToBase64String($bytes).Length | Should -BeLessOrEqual 65536
        $json = [Text.Encoding]::UTF8.GetString((Expand-GzipByte $bytes)) | ConvertFrom-Json
        @($json.PSObject.Properties.Name) | Should -Be @($corpusFiles.Name) -Because $rebuild
        foreach ($file in $corpusFiles) {
            $json.($file.Name) | Should -BeExactly (Get-MinifiedCorpusText $file.FullName) -Because $rebuild
            # The shortening must not change the data (e.g. indented lines in multi-line texts).
            $minified = Join-Path $TestDrive $file.Name
            [IO.File]::WriteAllText($minified, $json.($file.Name), (New-Object -TypeName System.Text.UTF8Encoding -ArgumentList $true))
            (Import-PowerShellDataFile -Path $minified | ConvertTo-Json -Depth 30 -Compress) |
                Should -BeExactly (Import-PowerShellDataFile -Path $file.FullName | ConvertTo-Json -Depth 30 -Compress) -Because "$($file.Name) without comments and indentation"
        }
    }

    It 'Start-SampleDocuments.ps1 contains the current generator' {
        $start = [IO.File]::ReadAllText((Join-Path $repoRoot 'scripts/Start-SampleDocuments.ps1'))
        $payload = [regex]::Match($start, "\`$payload = '([A-Za-z0-9+/=]+)'").Groups[1].Value
        $payload | Should -Not -BeNullOrEmpty
        $unpacked = Expand-GzipByte ([Convert]::FromBase64String($payload))
        [Convert]::ToBase64String($unpacked) | Should -BeExactly ([Convert]::ToBase64String([IO.File]::ReadAllBytes($generatorPath))) -Because $rebuild
    }

    It 'loads all corpus files and knows the mandatory sections of the storyline' {
        foreach ($file in $corpusFiles) { { Import-PowerShellDataFile -Path $file.FullName } | Should -Not -Throw -Because $file.Name }
        foreach ($key in 'Company', 'Ci', 'Timeline', 'Employees', 'Customers', 'Suppliers', 'Shops', 'Motifs', 'Labels', 'FolderNames',
            'Locale', 'Paths', 'Roles', 'Departments', 'Industries', 'Patterns', 'Office',
            'BirthPlaces', 'LocalCities', 'Phases', 'WebMenu', 'CardBookings', 'PasswordWords', 'NoteNames') {
            $company.Keys | Should -Contain $key
        }
        # Storyline and LabUsers.psd1 describe the same lab users.
        foreach ($sam in @($company.Employees | Where-Object { $labUsers.Users.SamAccountName -contains $_.Sam } | ForEach-Object Sam)) {
            $labUsers.Users.SamAccountName | Should -Contain $sam
        }
    }

    It 'uses only reserved domains (RFC 2606)' {
        $domains = [regex]::Matches($corpusText, '(?i)\b(?:[a-z0-9-]+\.)+(?:com|org|net|de|eu|io|info|biz)\b') | ForEach-Object Value | Select-Object -Unique
        foreach ($domain in $domains) { $domain | Should -Match '(^|\.)example\.(com|org|net)$' }
    }

    It 'uses only phone numbers for media productions (Bundesnetzagentur or Ofcom)' {
        $numbers = [regex]::Matches(($corpusText + "`n" + $generatorText), $corpusPhone.Find) | ForEach-Object Value | Select-Object -Unique
        $numbers | Should -Not -BeNullOrEmpty
        foreach ($number in $numbers) { $number | Should -Match $corpusPhone.Allowed }
        $corpusText | Should -Not -Match $corpusPhone.Foreign -Because 'phone numbers of the other country do not belong in this corpus'
    }

    It 'uses only placeholders that the generator fills' {
        $names = [regex]::Matches($corpusText, '\{([A-Za-z][A-Za-z0-9]*)\}') | ForEach-Object { $_.Groups[1].Value } | Select-Object -Unique
        $context = [regex]::Match($generatorText, '(?s)function Get-TextContext \{.*?\n\}').Value
        foreach ($name in $names) { $context | Should -Match "\b$name = " -Because "{$name} needs a value in Get-TextContext" }
        $apostrophes = '[{0}{1}{2}]' -f [char]0x2018, [char]0x2019, [char]0x201A
        $corpusText | Should -Not -Match $apostrophes -Because 'typographic apostrophes end strings in PowerShell'
    }

    It 'uses only labels, folder names and motif formats from the storyline' {
        foreach ($key in [regex]::Matches($generatorText, '\$L\.([A-Za-z]+)') | ForEach-Object { $_.Groups[1].Value } | Select-Object -Unique) {
            $company.Labels.Keys | Should -Contain $key
        }
        foreach ($key in [regex]::Matches($generatorText, '\$F\.([A-Za-z]+)') | ForEach-Object { $_.Groups[1].Value } | Select-Object -Unique) {
            $company.FolderNames.Keys | Should -Contain $key
        }
        $shapes = [regex]::Match($generatorText, '(?s)\$ShapeSizes = @\{.*?\n\}').Value
        foreach ($motif in $company.Motifs) { $shapes | Should -Match ("'?{0}'?\s*=\s*@\{{" -f [regex]::Escape($motif.Format)) }
    }

    It 'finds every key of the language-dependent sections in the storyline' {
        # Access in the generator -> section in Company.psd1 (AreaName has the same keys as Paths).
        $sections = [ordered]@{
            '$Locale.' = 'Locale'; '$Paths.' = 'Paths'; '$AreaName.' = 'Paths'; '$Roles.' = 'Roles'; '$Office.' = 'Office'; '$Patterns.' = 'Patterns'
            '$C.Departments.' = 'Departments'; '$C.Company.' = 'Company'
        }
        foreach ($prefix in $sections.Keys) {
            $keys = @([regex]::Matches($generatorText, ('{0}([A-Za-z]+)' -f [regex]::Escape($prefix))) | ForEach-Object { $_.Groups[1].Value } | Where-Object { $_ -cnotin 'Keys', 'Values', 'Count' } | Select-Object -Unique)
            $keys | Should -Not -BeNullOrEmpty -Because "the generator uses $prefix"
            foreach ($key in $keys) { $company[$sections[$prefix]].Keys | Should -Contain $key -Because "$prefix$key" }
        }
        foreach ($layout in 'Title', 'Content', 'ImageRight', 'ImageFull', 'Section', 'Closing') { $company.Office.Layouts.Keys | Should -Contain $layout }
        foreach ($site in 'HQ', 'Branch') { @($company.Company.Sites.Key) | Should -Contain $site }
        foreach ($site in $company.Company.Sites) { foreach ($key in 'Key', 'Code', 'Name', 'City', 'Dial') { $site.Keys | Should -Contain $key } }
        foreach ($sam in @($company.Roles.Values | ForEach-Object { $_ })) { @($company.Employees.Sam) | Should -Contain $sam }
        @($company.Suppliers | Where-Object { $_.Role -eq 'TaxAdvisor' }) | Should -HaveCount 1
    }

    It 'uses language-neutral IDs for departments, industries, policies and promotional items' {
        foreach ($employee in $company.Employees) { $company.Departments.Keys | Should -Contain $employee.Department -Because $employee.Sam }
        $textFiles = ($corpusFiles | Where-Object Name -Like 'Texts-*' | ForEach-Object { [IO.File]::ReadAllText($_.FullName) }) -join "`n"
        $industries = @($company.Customers.Industry) + @([regex]::Matches($textFiles, "Industry = '([^']+)'") | ForEach-Object { $_.Groups[1].Value })
        foreach ($industry in $industries | Select-Object -Unique) { $company.Industries.Keys | Should -Contain $industry }
        $texture = [regex]::Match($generatorText, '\$IndustryTexture = @\{[^\n]*\}').Value
        foreach ($industry in $company.Industries.Keys) { $texture | Should -Match ("\b{0} = '" -f $industry) }
        $texts = Import-PowerShellDataFile -Path (Join-Path $corpusDir 'Texts-Company.psd1')
        foreach ($policy in $texts.Policy) {
            $company.Paths.Keys | Should -Contain $policy.Folder -Because $policy.Title
            $company.Labels.Keys | Should -Contain $policy.Classification -Because $policy.Title
        }
    }

    It 'files only into folders from FileServer.psd1 (Paths)' {
        $folders = @($fileServer.Folders.Path)
        $targets = @($company.Paths.Values) + @($company.Company.Sites | ForEach-Object { '{0}\{1}' -f $company.Paths.Marketing, $_.Name })
        foreach ($path in $targets) {
            @($folders | Where-Object { $path -eq $_ -or $path.StartsWith($_ + '\') }) | Should -Not -BeNullOrEmpty -Because "$path missing in FileServer.psd1"
        }
    }

    It 'puts the legacy issues into folders that the generator fills' {
        $folderNames = @($company.FolderNames.Values | ForEach-Object { $_ })
        foreach ($item in $fileServer.Legacy | Where-Object { $_.Type -in 'UserAce', 'BrokenInheritance', 'OwnerOnly' }) {
            $folderNames | Should -Contain (Split-Path -Path ($item.Path -replace '\\', '/') -Leaf)
        }
    }

    It 'generates valid files without open placeholders, <Variant> (smoke test)' -ForEach @(
        @{ Variant = 'without raster graphics'; Raster = $false; SizeMB = 6; Skip = $false }
        # With raster graphics the files are larger, all file kinds need more volume.
        @{ Variant = 'with raster graphics'; Raster = $true; SizeMB = 20; Skip = -not $isWindowsHost }
    ) {
        if ($Skip) { Set-ItResult -Skipped -Because 'raster graphics (System.Drawing) only on Windows'; return }
        $target = Join-Path $TestDrive "daten-$Raster"
        $labRoot = Join-Path $TestDrive "lab-$Raster"
        $arguments = @('-NoProfile', '-NonInteractive', '-File', $generatorPath, '-TargetPath', $target, '-TargetSizeMB', "$SizeMB", '-LabRoot', $labRoot,
            '-CorpusPath', $corpusDir, '-LabUsersPath', $labUsersPath, '-ReferenceDate', '2026-11-24',
            '-WorkerCount', '1', '-TimeBudgetMinutes', '0')
        if (-not $Raster) { $arguments += '-NoRaster' }
        & (Get-Process -Id $PID).Path @arguments | Out-Null
        $LASTEXITCODE | Should -Be 0 -Because (Get-Content -Path (Join-Path $labRoot 'Logs/New-SampleDocuments.log') -Raw)
        (Get-Content -Path (Join-Path $labRoot 'Logs/New-SampleDocuments.log') -Raw) | Should -Not -MatchExactly 'WARNING:|ERROR:'
        $files = @(Get-ChildItem -Path $target -Recurse -File)
        # With raster graphics images fill the volume earlier, presentations then come later.
        $expected = if ($Raster) { '.docx', '.xlsx', '.pdf', '.jpg', '.png' } else { '.docx', '.xlsx', '.pptx', '.pdf' }
        foreach ($extension in $expected) { @($files | Where-Object Extension -EQ $extension).Count | Should -BeGreaterThan 0 -Because "$extension missing" }
        @($files | Where-Object Name -Match '\{[A-Za-z]+\}') | Should -BeNullOrEmpty
        $years = @($files | ForEach-Object { $_.LastWriteTime.Year } | Select-Object -Unique)
        $years.Count | Should -BeGreaterThan 5
        # ZipFile is in an assembly of its own under .NET Framework (Windows PowerShell 5.1).
        Add-Type -AssemblyName System.IO.Compression, System.IO.Compression.FileSystem
        foreach ($file in $files | Where-Object Extension -In '.docx', '.xlsx', '.pptx' | Select-Object -First 40) {
            $zip = [IO.Compression.ZipFile]::OpenRead($file.FullName)
            try {
                @($zip.Entries.FullName) | Should -Contain '[Content_Types].xml'
                foreach ($entry in $zip.Entries | Where-Object { $_.FullName -match '\.(xml|rels)$' }) {
                    $reader = New-Object -TypeName System.IO.StreamReader -ArgumentList $entry.Open()
                    $xml = $reader.ReadToEnd()
                    $reader.Dispose()
                    { [xml]$xml } | Should -Not -Throw -Because "$($file.Name)/$($entry.FullName)"
                    $xml | Should -Not -Match '\{[A-Z][A-Za-z0-9]+\}' -Because "$($file.Name)/$($entry.FullName) has an open placeholder"
                    if ($Language -eq 'en') {
                        # English documents without German leftovers from generator or corpus.
                        $xml | Should -Not -Match '[äöüÄÖÜß€]|Mustermann|\+49 |\bSeite \d' -Because "$($file.Name)/$($entry.FullName) contains German"
                    }
                }
            }
            finally { $zip.Dispose() }
        }
        foreach ($file in $files | Where-Object Extension -EQ '.pdf' | Select-Object -First 40) {
            $bytes = [IO.File]::ReadAllBytes($file.FullName)
            [Text.Encoding]::ASCII.GetString($bytes, 0, 5) | Should -Be '%PDF-'
            [Text.Encoding]::ASCII.GetString($bytes, $bytes.Length - 6, 6) | Should -Match '%%EOF'
        }
    }
}

Describe 'infra/main.bicep' {
    BeforeAll {
        $mainBicep = Get-Content -Path (Join-Path $repoRoot 'infra/main.bicep') -Raw
        $shutdownModules = @([regex]::Matches($mainBicep, "(?ms)^module \w+ 'modules/auto-shutdown\.bicep'.*?^\}") | ForEach-Object Value)
    }

    It 'shuts down the Exchange VM automatically' {
        ($shutdownModules -join "`n") | Should -Match 'names\.exchangeVm'
    }

    It 'shuts down the file server automatically' {
        ($shutdownModules -join "`n") | Should -Match 'names\.fsVm'
    }

    It 'never deallocates the first DC automatically (SYSVOL would be non-authoritative afterwards)' {
        $shutdownModules | Should -Not -BeNullOrEmpty
        foreach ($module in $shutdownModules) {
            $module | Should -Not -Match 'names\.dcVm\b'
        }
    }

    It 'always creates the auto-shutdown (cannot be turned off) with a selectable time zone' {
        $shutdownModules | Should -HaveCount 4
        ($shutdownModules -match 'names\.exchangeVm') | Should -Match "auto-shutdown\.bicep' = \{"
        foreach ($module in $shutdownModules) {
            $module | Should -Not -Match 'empty\(autoShutdownTime\)'
            $module | Should -Match 'timeZoneId: autoShutdownTimeZone'
            $module | Should -Match 'shutdownTime: shutdownTime\b'
        }
    }

    It 'creates the auto-shutdown only after the last deployment step (lab-finalize)' {
        foreach ($module in $shutdownModules) {
            $module | Should -Match 'dependsOn: \[\s*labFinalize\s*\]'
        }
    }
}
