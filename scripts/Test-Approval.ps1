<#
.SYNOPSIS
Makes sure that the approval of an environment was a real one.

.DESCRIPTION
GitHub starts this job only after a required reviewer has approved the "<environment>-approval" GitHub environment.
Without reviewers on it, GitHub starts the job straight away. This check then stops the pipeline, so that nothing
reaches the environment without an approval.
#>
param([Parameter(Mandatory)] [string] $Environment)

$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot 'AvdOps.psm1') -Force

$count = & gh api "repos/$env:GITHUB_REPOSITORY/environments/$Environment-approval" --jq '[.protection_rules[] | select(.type == "required_reviewers") | .reviewers[]] | length'
if ($LASTEXITCODE -ne 0 -or "$count" -notmatch '^\d+$') { throw "GitHub did not say who must approve $Environment, so nothing was changed." }
if ([int]"$count" -eq 0) {
    throw "The GitHub environment '$Environment-approval' has no required reviewers, so nothing was changed. See docs/production.md, step 5."
}
Write-Summary "$Environment was approved by a required reviewer. The name is on this page, under the approval."
