# Rules for test code. Production code (src/, scripts/) uses the stricter file at
# the repository root.
@{
    Severity     = @('Error', 'Warning', 'Information')
    ExcludeRules = @(
        'PSAvoidUsingWriteHost'
        # Pester assigns in BeforeAll/BeforeEach and reads in It; the analyzer
        # cannot see across those script blocks.
        'PSUseDeclaredVarsMoreThanAssignments'
        # Helpers only create and delete their own temporary folders.
        'PSUseShouldProcessForStateChangingFunctions'
        'PSUseSingularNouns'
        # param() blocks fed to InModuleScope are reported as unused.
        'PSReviewUnusedParameter'
        'PSAvoidUsingPositionalParameters'
    )
}
