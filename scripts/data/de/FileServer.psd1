# Shares, folders, groups and permissions of the file server <K>-FS01.
# Paths are relative to Root. OUs are relative to the company OU "LEARN-<trainee>" (see LabUsers.psd1).
# Permissions by AGDLP: user -> global group (GG-*) -> domain local group (DL-FS-<Stem>-M/-R) -> NTFS.
# Special principals: '@DomainUsers' (Domain Users), '@Everyone' (Everyone), '@AuthenticatedUsers'.
# Rights: 'M' = Modify, 'RX' = Read and execute, 'F' = Full control.
@{
    DriveLetter          = 'F'
    VolumeLabel          = 'Daten'
    Root                 = 'F:\Shares'

    GlobalGroups         = @(
        @{ Name = 'GG-Geschaeftsleitung'; OrganizationalUnit = 'OU=Groups,OU=Berlin,OU=Branch'; Description = 'Geschaeftsleitung'; Members = @('MMustermann', 'EMustermann', 'CHerz') }
        @{ Name = 'GG-Marketing-Berlin'; OrganizationalUnit = 'OU=Groups,OU=Berlin,OU=Branch'; Description = 'Marketing Standort Berlin'; Members = @('EMustermann', 'JDoe', 'KAnders', 'VSpula', 'LMayer', 'MiriamG', 'MeganB', 'AlexW', 'HenriettaM', 'NestorW') }
        @{ Name = 'GG-Marketing-Hamburg'; OrganizationalUnit = 'OU=Groups,OU=Hamburg,OU=Branch'; Description = 'Marketing Standort Hamburg'; Members = @('CHerz', 'WErnst', 'JFrick', 'SHarz', 'WLonska', 'RJung', 'LeeG', 'GradyA', 'LynneR', 'JohannaL') }
        @{ Name = 'GG-Buchhaltung'; OrganizationalUnit = 'OU=Groups,OU=Berlin,OU=Branch'; Description = 'Buchhaltung'; Members = @('MMustermann', 'PradeepG') }
        @{ Name = 'GG-Personal'; OrganizationalUnit = 'OU=Groups,OU=Berlin,OU=Branch'; Description = 'Personalabteilung'; Members = @('EMustermann', 'DiegoS', 'JoniS') }
        @{ Name = 'GG-Vertrieb'; OrganizationalUnit = 'OU=Groups,OU=Berlin,OU=Branch'; Description = 'Vertrieb und Kundenberatung'; Members = @('JDoe', 'CHerz', 'PattiF', 'IsaiahL', 'LidiaH', 'AdeleV') }
        @{ Name = 'GG-IT'; OrganizationalUnit = 'OU=Groups,OU=Berlin,OU=Branch'; Description = 'IT (noch ohne Mitglieder)'; Members = @() }
    )

    # OU and description of the domain local resource groups DL-FS-* ({0} = server, {1} = folder path).
    DomainLocalGroupOrganizationalUnit = 'OU=Groups,OU=Administration'
    DomainLocalGroupDescription        = @{ M = 'Aendern auf \\{0}\...\{1}'; R = 'Lesen auf \\{0}\...\{1}' }

    # Protected = remove inheritance from F:\ (Administrators and SYSTEM always get full control).
    # List      = only "List folder contents" on exactly this folder (no inheritance), to enter the share.
    # Stem      = creates DL-FS-<Stem>-M (Modify) and DL-FS-<Stem>-R (Read), members from Modify/Read.
    Folders              = @(
        @{ Path = 'Abteilungen'; Protected = $true; List = @('@DomainUsers') }
        @{ Path = 'Abteilungen\Allgemein'; Stem = 'Allgemein'; Modify = @('GG-Geschaeftsleitung'); Read = @('@DomainUsers') }
        @{ Path = 'Abteilungen\Geschaeftsleitung'; Stem = 'Geschaeftsleitung'; Modify = @('GG-Geschaeftsleitung'); Read = @() }
        @{ Path = 'Abteilungen\Buchhaltung'; Stem = 'Buchhaltung'; Modify = @('GG-Buchhaltung'); Read = @('GG-Geschaeftsleitung') }
        @{ Path = 'Abteilungen\Personal'; Stem = 'Personal'; Modify = @('GG-Personal'); Read = @('GG-Geschaeftsleitung') }
        @{ Path = 'Abteilungen\Marketing'; Stem = 'Marketing'; Modify = @(); Read = @('GG-Marketing-Berlin', 'GG-Marketing-Hamburg', 'GG-Geschaeftsleitung') }
        @{ Path = 'Abteilungen\Marketing\Berlin'; Stem = 'Marketing-Berlin'; Modify = @('GG-Marketing-Berlin'); Read = @() }
        @{ Path = 'Abteilungen\Marketing\Hamburg'; Stem = 'Marketing-Hamburg'; Modify = @('GG-Marketing-Hamburg'); Read = @() }
        @{ Path = 'Abteilungen\Vertrieb'; Stem = 'Vertrieb'; Modify = @('GG-Vertrieb'); Read = @('GG-Geschaeftsleitung', 'GG-Marketing-Berlin', 'GG-Marketing-Hamburg') }
        @{ Path = 'Abteilungen\IT'; Stem = 'IT'; Modify = @('GG-IT'); Read = @() }
        @{ Path = 'Projekte'; Protected = $true; Stem = 'Projekte'; Modify = @('GG-Marketing-Berlin', 'GG-Marketing-Hamburg', 'GG-Vertrieb', 'GG-Geschaeftsleitung'); Read = @('GG-Buchhaltung') }
        @{ Path = 'Projekte\Praktikum' }
        @{ Path = 'Archiv'; Protected = $true; Stem = 'Archiv'; Modify = @('GG-Geschaeftsleitung'); Read = @('@DomainUsers') }
        @{ Path = 'Scans'; Protected = $true; Stem = 'Scans'; Modify = @('@DomainUsers'); Read = @() }
        @{ Path = 'Home'; Protected = $true; List = @('@DomainUsers') }
    )

    # Share permission always: Authenticated Users Modify, Administrators Full control. NTFS controls the access.
    Shares               = @(
        @{ Name = 'Abteilungen'; Path = 'Abteilungen'; Description = 'Abteilungsdaten Mustermann Medien' }
        @{ Name = 'Projekte'; Path = 'Projekte'; Description = 'Kundenprojekte' }
        @{ Name = 'Archiv'; Path = 'Archiv'; Description = 'Abgeschlossene Jahre, nur lesen' }
        @{ Name = 'Scans'; Path = 'Scans'; Description = 'Scan-Eingang der Multifunktionsgeraete' }
        @{ Name = 'Home$'; Path = 'Home'; Description = 'Basisordner der Benutzer' }
    )

    # Home folders: Home\<SamAccountName>, user Modify and owner, AD attributes HomeDrive/HomeDirectory.
    HomeFolders          = @{ Path = 'Home'; Share = 'Home$'; DriveLetter = 'H:' }

    # Deliberate legacy issues for chapter 8 of the exercises (find, assess, fix).
    Legacy               = @(
        # Single user directly in the ACL instead of through a group.
        @{ Type = 'UserAce'; Path = 'Abteilungen\Buchhaltung\Reisekosten'; Principal = 'KAnders'; Rights = 'M' }
        # Inheritance broken and Everyone may read applications (ABE shows the folder to everyone).
        @{ Type = 'BrokenInheritance'; Path = 'Abteilungen\Personal\Bewerbungen'; Principal = '@Everyone'; Rights = 'RX' }
        # Former intern: account deleted (AD Recycle Bin), his SID stays in the ACLs.
        # SampleSource: some documents from this folder end up in his home folder (subfolder DocumentsFolder).
        @{ Type = 'OrphanedSid'; SamAccountName = 'PPraktikant'; GivenName = 'Paul'; Surname = 'Praktikant'; Description = 'Praktikum Marketing, ausgeschieden'; OrganizationalUnit = 'OU=Users,OU=Berlin,OU=Branch'; Paths = @('Projekte\Praktikum', 'Home\PPraktikant'); SampleSource = 'Abteilungen\Marketing\Berlin'; DocumentsFolder = 'Dokumente'; Rights = 'M' }
        # Private folder without Administrators (only user and SYSTEM): "Access denied" for Domain Admins.
        @{ Type = 'OwnerOnly'; Path = 'Home\JFrick\Privat'; Principal = 'JFrick' }
        # Scanner share: Everyone full control on share and NTFS.
        @{ Type = 'EveryoneFull'; Share = 'Scans' }
    )
}
