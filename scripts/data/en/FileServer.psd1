# Shares, folders, groups and permissions of the file server <K>-FS01, English variant (Contoso Ltd, UK).
# Same structure as scripts/data/de/FileServer.psd1 (legacy issues of the same type, folders and groups by analogy).
# Paths are relative to Root. OUs are relative to the company OU "LEARN-<trainee>" (see LabUsers.psd1).
# Permissions by AGDLP: user -> global group (GG-*) -> domain local group (DL-FS-<Stem>-M/-R) -> NTFS.
# Special principals: '@DomainUsers' (Domain Users), '@Everyone' (Everyone), '@AuthenticatedUsers'.
# Rights: 'M' = Modify, 'RX' = Read and execute, 'F' = Full control.
@{
    DriveLetter          = 'F'
    VolumeLabel          = 'Data'
    Root                 = 'F:\Shares'

    GlobalGroups         = @(
        @{ Name = 'GG-Management'; OrganizationalUnit = 'OU=Groups,OU=London,OU=Branch'; Description = 'Management'; Members = @('FBloggs', 'JBloggs', 'CWhitfield') }
        @{ Name = 'GG-Marketing-London'; OrganizationalUnit = 'OU=Groups,OU=London,OU=Branch'; Description = 'Marketing, London office'; Members = @('JBloggs', 'OBennett', 'HCarter', 'ECollins', 'SPatel', 'MiriamG', 'MeganB', 'AlexW', 'HenriettaM', 'NestorW') }
        @{ Name = 'GG-Marketing-Manchester'; OrganizationalUnit = 'OU=Groups,OU=Manchester,OU=Branch'; Description = 'Marketing, Manchester office'; Members = @('CWhitfield', 'GTurner', 'WHughes', 'TWright', 'ZNowak', 'DPrice', 'LeeG', 'GradyA', 'LynneR', 'JohannaL') }
        @{ Name = 'GG-Accounts'; OrganizationalUnit = 'OU=Groups,OU=London,OU=Branch'; Description = 'Accounts'; Members = @('FBloggs', 'PradeepG') }
        @{ Name = 'GG-HR'; OrganizationalUnit = 'OU=Groups,OU=London,OU=Branch'; Description = 'Human resources'; Members = @('JBloggs', 'DiegoS', 'JoniS') }
        @{ Name = 'GG-Sales'; OrganizationalUnit = 'OU=Groups,OU=London,OU=Branch'; Description = 'Sales and account management'; Members = @('OBennett', 'CWhitfield', 'PattiF', 'IsaiahL', 'LidiaH', 'AdeleV') }
        @{ Name = 'GG-IT'; OrganizationalUnit = 'OU=Groups,OU=London,OU=Branch'; Description = 'IT (no members yet)'; Members = @() }
    )

    # OU and description of the domain local resource groups DL-FS-* ({0} = server, {1} = folder path).
    DomainLocalGroupOrganizationalUnit = 'OU=Groups,OU=Administration'
    DomainLocalGroupDescription        = @{ M = 'Modify on \\{0}\...\{1}'; R = 'Read on \\{0}\...\{1}' }

    # Protected = remove inheritance from F:\ (Administrators and SYSTEM always get full control).
    # List      = only "List folder contents" on exactly this folder (no inheritance), to enter the share.
    # Stem      = creates DL-FS-<Stem>-M (Modify) and DL-FS-<Stem>-R (Read), members from Modify/Read.
    Folders              = @(
        @{ Path = 'Departments'; Protected = $true; List = @('@DomainUsers') }
        @{ Path = 'Departments\General'; Stem = 'General'; Modify = @('GG-Management'); Read = @('@DomainUsers') }
        @{ Path = 'Departments\Management'; Stem = 'Management'; Modify = @('GG-Management'); Read = @() }
        @{ Path = 'Departments\Accounts'; Stem = 'Accounts'; Modify = @('GG-Accounts'); Read = @('GG-Management') }
        @{ Path = 'Departments\HR'; Stem = 'HR'; Modify = @('GG-HR'); Read = @('GG-Management') }
        @{ Path = 'Departments\Marketing'; Stem = 'Marketing'; Modify = @(); Read = @('GG-Marketing-London', 'GG-Marketing-Manchester', 'GG-Management') }
        @{ Path = 'Departments\Marketing\London'; Stem = 'Marketing-London'; Modify = @('GG-Marketing-London'); Read = @() }
        @{ Path = 'Departments\Marketing\Manchester'; Stem = 'Marketing-Manchester'; Modify = @('GG-Marketing-Manchester'); Read = @() }
        @{ Path = 'Departments\Sales'; Stem = 'Sales'; Modify = @('GG-Sales'); Read = @('GG-Management', 'GG-Marketing-London', 'GG-Marketing-Manchester') }
        @{ Path = 'Departments\IT'; Stem = 'IT'; Modify = @('GG-IT'); Read = @() }
        @{ Path = 'Projects'; Protected = $true; Stem = 'Projects'; Modify = @('GG-Marketing-London', 'GG-Marketing-Manchester', 'GG-Sales', 'GG-Management'); Read = @('GG-Accounts') }
        @{ Path = 'Projects\Internship' }
        @{ Path = 'Archive'; Protected = $true; Stem = 'Archive'; Modify = @('GG-Management'); Read = @('@DomainUsers') }
        @{ Path = 'Scans'; Protected = $true; Stem = 'Scans'; Modify = @('@DomainUsers'); Read = @() }
        @{ Path = 'Home'; Protected = $true; List = @('@DomainUsers') }
    )

    # Share permission always: Authenticated Users Modify, Administrators Full control. NTFS controls the access.
    Shares               = @(
        @{ Name = 'Departments'; Path = 'Departments'; Description = 'Departmental data, Contoso' }
        @{ Name = 'Projects'; Path = 'Projects'; Description = 'Client projects' }
        @{ Name = 'Archive'; Path = 'Archive'; Description = 'Closed years, read only' }
        @{ Name = 'Scans'; Path = 'Scans'; Description = 'Scan inbox of the multifunction printers' }
        @{ Name = 'Home$'; Path = 'Home'; Description = 'User home folders' }
    )

    # Home folders: Home\<SamAccountName>, user Modify and owner, AD attributes HomeDrive/HomeDirectory.
    HomeFolders          = @{ Path = 'Home'; Share = 'Home$'; DriveLetter = 'H:' }

    # Deliberate legacy issues for exercises (find, assess, fix), same types as in the German variant.
    Legacy               = @(
        # Single user directly in the ACL instead of through a group.
        @{ Type = 'UserAce'; Path = 'Departments\Accounts\Travel Expenses'; Principal = 'HCarter'; Rights = 'M' }
        # Inheritance broken and Everyone may read applications (ABE shows the folder to everyone).
        @{ Type = 'BrokenInheritance'; Path = 'Departments\HR\Applications'; Principal = '@Everyone'; Rights = 'RX' }
        # Former intern ("Ian Tern" = intern): account deleted (AD Recycle Bin), his SID stays in the ACLs.
        # SampleSource: some documents from this folder end up in his home folder (subfolder DocumentsFolder).
        @{ Type = 'OrphanedSid'; SamAccountName = 'ITern'; GivenName = 'Ian'; Surname = 'Tern'; Description = 'Marketing internship, left'; OrganizationalUnit = 'OU=Users,OU=London,OU=Branch'; Paths = @('Projects\Internship', 'Home\ITern'); SampleSource = 'Departments\Marketing\London'; DocumentsFolder = 'Documents'; Rights = 'M' }
        # Private folder without Administrators (only user and SYSTEM): "Access denied" for Domain Admins.
        @{ Type = 'OwnerOnly'; Path = 'Home\WHughes\Private'; Principal = 'WHughes' }
        # Scanner share: Everyone full control on share and NTFS.
        @{ Type = 'EveryoneFull'; Share = 'Scans' }
    )
}
