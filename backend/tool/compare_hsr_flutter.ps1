[CmdletBinding()]
param(
    [Parameter(Mandatory=$true)][string]$BaselineLog,
    [Parameter(Mandatory=$true)][string]$BranchLog
)
$ErrorActionPreference = 'Stop'

# Each input must contain a single "flutter test -r expanded" run.
function Read-HsrFlutterRun {
    param([string]$Log)
    $names = [System.Collections.Generic.List[string]]::new()
    $summary = $null
    foreach ($line in [System.IO.File]::ReadLines((Resolve-Path -LiteralPath $Log).Path)) {
        $clean = $line -replace '\x1b\[[0-9;]*m', ''
        if ($clean -match '^\d+:\d+(?::\d+)? \+(?<pass>\d+)(?: ~\d+)?(?: -(?<fail>\d+))?: (Some tests failed|All tests passed)[.!]') {
            if ($summary) { throw "Expected a single run in $Log" }
            $summary = [pscustomobject]@{
                Passed = [int]$Matches['pass']
                Failed = [int]$Matches['fail']
            }
        } elseif ($clean -match '^\d+:\d+(?::\d+)? \+\d+(?: ~\d+)?(?: -\d+)?: (?<test>.+) \[E\]\s*$') {
            $name = $Matches['test'].Replace('\','/')
            $name = $name -replace '^(?:loading )?.*?/app/test/', 'test/'
            $names.Add($name)
        }
    }
    if (!$summary -or $names.Count -ne $summary.Failed) {
        throw "Incomplete or unsupported expanded Flutter log: $Log"
    }
    [pscustomobject]@{Passed=$summary.Passed; Failed=$summary.Failed; Names=$names.ToArray()}
}

$baseline = Read-HsrFlutterRun $BaselineLog
$branch = Read-HsrFlutterRun $BranchLog
Write-Output "Baseline $($baseline.Passed) passed, $($baseline.Failed) failed"
Write-Output "Branch   $($branch.Passed) passed, $($branch.Failed) failed"
$diff = @(Compare-Object -ReferenceObject $baseline.Names -DifferenceObject $branch.Names -CaseSensitive)
foreach ($row in $diff) {
    $kind = if ($row.SideIndicator -eq '=>') { 'NEW' } else { 'NO LONGER FAILING' }
    Write-Output "$kind $($row.InputObject)"
}
if ($diff | Where-Object SideIndicator -EQ '=>') { throw 'New failing Flutter tests found.' }
Write-Output 'No new failing test names. Review baseline failures and compare their causes separately.'
