# Settings for PSScriptAnalyzer (local and in the CI).
@{
    Severity     = @('Error', 'Warning')
    ExcludeRules = @(
        # False positive: the script parameters are used inside functions at script level,
        # the rule does not detect that.
        'PSReviewUnusedParameter'
    )
    Rules        = @{
        # The VM scripts run under Windows PowerShell 5.1 (Run Command), tools and tests also under pwsh 7.
        PSUseCompatibleSyntax = @{
            Enable         = $true
            TargetVersions = @('5.1', '7.4')
        }
    }
}
