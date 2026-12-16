[CmdletBinding()]
param(
    [switch]$Full,
    [switch]$Build,
    [switch]$Advanced,
    [switch]$Device,
    [switch]$SkipPubGet,
    [string]$Model,
    [ValidateRange(1,65535)][int]$Port = 18573
)
$ErrorActionPreference = 'Stop'
$root = (Resolve-Path (Join-Path $PSScriptRoot '../..')).Path
$failures = [System.Collections.Generic.List[string]]::new()
function Invoke-HsrCheck {
    param([string]$Directory, [string]$Program, [string[]]$Arguments)
    Push-Location -LiteralPath (Join-Path $root $Directory)
    try {
        Write-Host "[$Directory] $Program $Arguments"
        & $Program @Arguments
        if ($LASTEXITCODE -ne 0) { $failures.Add("$Directory $Program $Arguments") }
    } catch {
        $failures.Add($_.Exception.Message)
    } finally { Pop-Location }
}
Invoke-HsrCheck '.' git @('rev-parse','HEAD')
Invoke-HsrCheck '.' flutter @('--version')
Invoke-HsrCheck '.' dart @('--version')
foreach ($project in @('core','backend','app')) {
    if ($SkipPubGet) {
        if ($project -eq 'core' -and !$Full) { continue }
        if (!(Test-Path -LiteralPath (Join-Path $root "$project/.dart_tool/package_config.json"))) {
            throw "Missing resolved dependencies for $project. Run without -SkipPubGet first."
        }
        continue
    }
    $runner = if ($project -eq 'app') { 'flutter' } else { 'dart' }
    Invoke-HsrCheck $project $runner @('pub','get')
}
if ($failures.Count) { throw ($failures -join [Environment]::NewLine) }
Invoke-HsrCheck backend dart @('analyze','lib/src/sub_agent','tool/hsr_local_check.dart')
$cases = @(Get-ChildItem -LiteralPath (Join-Path $root 'backend/test') -Filter 'hsr*_test.dart' | ForEach-Object { "test/$($_.Name)" })
if (!$cases.Count) { throw 'HSR tests missing' }
Invoke-HsrCheck backend dart (@('test','-j','1','-r','expanded') + $cases)
Invoke-HsrCheck app dart @('analyze','lib/services/sub_agent_controller.dart','lib/widgets/sub_agent_bar.dart')
Invoke-HsrCheck app flutter @('test','--no-pub','-r','expanded','test/sub_agent_controller_test.dart','test/sub_agent_bar_test.dart')
if ($Full) {
    Invoke-HsrCheck core dart @('test','-j','2','-r','expanded')
    Invoke-HsrCheck backend dart @('test','-j','1','-r','expanded')
    Invoke-HsrCheck app flutter @('test','--no-pub','-j','4','-r','expanded')
}
if ($Model) { Invoke-HsrCheck backend dart @('run','tool/hsr_local_check.dart',"$Port",$Model) }
if ($Build -or $Advanced) {
    $options = @('build','apk','--debug','--no-pub','--target-platform','android-arm64')
    if ($Advanced) { $options += '--dart-define=HERACLES_HSR_ADVANCED=true' }
    Invoke-HsrCheck app flutter $options
    $gradle = if (Test-Path -LiteralPath (Join-Path $root 'app/android/gradlew.bat')) { './gradlew.bat' } else { 'gradle' }
    Invoke-HsrCheck 'app/android' $gradle @(':app:testDebugUnitTest','--tests','com.theohowie.heracles.bridge.AgentServiceWorkTest','--tests','com.theohowie.heracles.bridge.AgentSummaryHistoryTest')
}
if ($Device) {
    Invoke-HsrCheck '.' adb @('devices','-l')
    & (Join-Path $PSScriptRoot 'check_hsr_device.ps1')
    Invoke-HsrCheck '.' adb @('shell','dumpsys','activity','services','com.theohowie.heracles')
}
Invoke-HsrCheck '.' git @('status','--short')
if ($failures.Count) { throw ($failures -join [Environment]::NewLine) }
Write-Host 'Selected commands passed. Manual acceptance is still required.'
