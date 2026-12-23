@{
    Severity     = @('Error', 'Warning')
    ExcludeRules = @(
        # These functions act on many items at once, so plural names read better.
        'PSUseSingularNouns'
        # The scripts run unattended in GitHub Actions. Approval happens in the pull request.
        'PSUseShouldProcessForStateChangingFunctions'
        # Workflow logs are the intended output.
        'PSAvoidUsingWriteHost'
        # Reports parameters as unused when a script block or nested function uses them.
        'PSReviewUnusedParameter'
    )
}
