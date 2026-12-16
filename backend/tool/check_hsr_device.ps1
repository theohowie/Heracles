[CmdletBinding()]
param()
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
Write-Output 'Device and installed package checks passed. Verify the installed build and service behavior manually.'
