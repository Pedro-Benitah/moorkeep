@{
    Severity     = @('Error', 'Warning', 'Information')

    # Every exception is justified here or next to the code with SuppressMessage.
    ExcludeRules = @(
        # The installer, test and maintenance scripts are console programs; their
        # progress output must reach the user, not the pipeline.
        'PSAvoidUsingWriteHost'
    )

    Rules        = @{
        PSUseCompatibleSyntax  = @{
            Enable         = $true
            TargetVersions = @('5.1', '7.4')
        }
        PSPlaceOpenBrace       = @{ Enable = $true; OnSameLine = $true }
        PSUseConsistentIndentation = @{ Enable = $true; IndentationSize = 4; Kind = 'space' }
    }
}
