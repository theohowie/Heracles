[CmdletBinding()]
param([string]$ExpectedApk)
$ErrorActionPreference = 'Stop'

# Read-only, suitable for checking the phone without running Dart tests.
function Read-HsrAdb {
    param([string[]]$Arguments)
    $result = & adb @Arguments
    if ($LASTEXITCODE -ne 0) { throw "adb $Arguments failed. Check USB authorization and ANDROID_SERIAL." }
    return ($result -join "`n").Trim()
}
$state = Read-HsrAdb @('get-state')
if ($state -ne 'device') { throw "Device is not ready ($state)." }
$sdk = Read-HsrAdb @('shell','getprop','ro.build.version.sdk')
$abis = Read-HsrAdb @('shell','getprop','ro.product.cpu.abilist')
Write-Output "Android SDK $sdk, supported ABIs $abis"
if ($sdk -notmatch '^\d+$' -or [int]$sdk -lt 31) { throw 'Heracles requires API 31 or newer.' }
if (($abis -split ',') -notcontains 'arm64-v8a') { throw 'This APK requires arm64-v8a.' }
$package = Read-HsrAdb @('shell','pm','path','com.theohowie.heracles')
if ($package -notmatch '(?m)^package:.+\.apk\s*$') { throw 'Heracles APK not found for this user.' }
if ($ExpectedApk) {
    # pm output is remote input. Only accept the standard, single base path
    # for an unsplit debug APK before passing it back to the device shell.
    if ($package -cnotmatch '^package:(/data/app/[a-zA-Z0-9_~+=./-]+/base\.apk)$') {
        throw 'Cannot compare a split APK or a nonstandard package path.'
    }
    $installedPath = $Matches[1]
    $expected = (Get-FileHash -LiteralPath $ExpectedApk -Algorithm SHA256).Hash
    $actual = Read-HsrAdb @('shell','sha256sum',$installedPath)
    if ($actual -notmatch '^([a-f0-9]{64})\s+' -or $Matches[1] -ne $expected) {
        throw "Installed APK does not match $ExpectedApk"
    }
    Write-Output "Installed APK matches SHA256 $expected"
}
Write-Output 'Device and package checks passed. Service behavior requires manual verification.'
