[CmdletBinding()]
param(
    [switch]$Full,
    [switch]$Build,
    [switch]$Advanced,
    [switch]$Kernel,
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
& (Join-Path $root 'backend/test/hsr_artifacts_test.ps1')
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
$advancedFlag = 'HERACLES_HSR_ADVANCED=true'
Invoke-HsrCheck app flutter @('test','--no-pub','-r','expanded','--dart-define=HSR_TEST_DEPTH=1','test/sub_agent_controller_test.dart','test/sub_agent_bar_test.dart','test/sub_agent_mode_test.dart')
Invoke-HsrCheck app flutter @('test','--no-pub','-r','expanded',"--dart-define=$advancedFlag",'--dart-define=HSR_TEST_DEPTH=3','test/sub_agent_mode_test.dart')
if ($Kernel) {
    foreach ($mode in 'single','advanced') {
        $options = @('assemble','-dTargetPlatform=android-arm64','-dBuildMode=debug','-dTargetFile=lib/main.dart',"--output=build/hsr-$mode","--build-inputs=build/hsr-$mode.inputs")
        if ($mode -eq 'advanced') {
            $options += "-dDartDefines=$([Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($advancedFlag)))"
        }
        Invoke-HsrCheck app flutter ($options + 'kernel_snapshot_program')
        $inputs = Get-Content -LiteralPath (Join-Path $root "app/build/hsr-$mode.inputs") -Raw
        foreach ($source in 'app/lib/main.dart','app/lib/background/agent_background_entry.dart','app/lib/services/sub_agent_controller.dart','app/lib/widgets/sub_agent_bar.dart','backend/lib/src/sub_agent/session.dart') {
            if (!$inputs.Replace('\','/').Contains($source)) { throw "Missing $source in $mode kernel build inputs" }
        }
        $buildId = (Get-Content -LiteralPath (Join-Path $root "app/build/hsr-$mode/.last_build_id") -Raw).Trim()
        if ($buildId -notmatch '^[a-f0-9]{32}$') { throw "Invalid $mode build ID" }
        $kernelFile = Get-Item -LiteralPath (Join-Path $root "app/.dart_tool/flutter_build/$buildId/app.dill")
        if (!$kernelFile.Length) { throw "Empty $mode Dart kernel" }
        $digest = (Get-FileHash -LiteralPath $kernelFile.FullName -Algorithm SHA256).Hash
        Write-Output "Checked $mode Dart kernel inputs and output ($($kernelFile.Length) bytes, SHA256 $digest). Android native packaging is separate."
    }
}
if ($Full) {
    Invoke-HsrCheck core dart @('test','-j','2','-r','expanded')
    Invoke-HsrCheck backend dart @('test','-j','1','-r','expanded')
    Invoke-HsrCheck app flutter @('test','--no-pub','-j','4','-r','expanded')
}
if ($Model) { Invoke-HsrCheck backend dart @('run','tool/hsr_local_check.dart',"$Port",$Model) }
if ($Build -or $Advanced) {
    $options = @('build','apk','--debug','--no-pub','--target-platform','android-arm64')
    if ($Advanced) { $options += "--dart-define=$advancedFlag" }
    $beforeBuild = $failures.Count
    Invoke-HsrCheck app flutter $options
    if ($failures.Count -ne $beforeBuild) { throw ($failures -join [Environment]::NewLine) }
    $mode = if ($Advanced) { 'advanced' } else { 'single' }
    $apk = Join-Path $root 'app/build/app/outputs/flutter-apk/app-debug.apk'
    & (Join-Path $PSScriptRoot 'check_hsr_apk.ps1') -Apk $apk
    $saved = Join-Path $root "app/build/hsr-$mode-debug.apk"
    Copy-Item -LiteralPath $apk -Destination $saved
    Write-Output "Saved $saved"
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
