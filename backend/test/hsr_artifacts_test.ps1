[CmdletBinding()]
param()
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.IO.Compression.FileSystem
$tool = Join-Path $PSScriptRoot '../tool'
$fixture = [IO.Path]::GetTempFileName()
function Assert-HsrRejected {
    param([scriptblock]$Action, [string]$Reason)
    try { & $Action | Out-Null } catch {
        if ($_.Exception.Message -notmatch $Reason) { throw }
        return
    }
    throw "Expected a failure matching $Reason"
}
function Write-HsrZipFixture {
    param([string]$Case)
    $output = [IO.File]::Create($fixture)
    try {
        $zip = [IO.Compression.ZipArchive]::new($output, [IO.Compression.ZipArchiveMode]::Create)
        try {
            $names = @('AndroidManifest.xml','classes.dex','assets/flutter_assets/kernel_blob.bin','lib/arm64-v8a/libflutter.so','lib/arm64-v8a/libsqlite3.so')
            if ($Case -eq 'duplicate') { $names += $names[-1] }
            foreach ($name in $names) {
                if ($name.EndsWith('sqlite3.so') -and $Case -eq 'missing') { continue }
                $entry = $zip.CreateEntry($name)
                if ($name.EndsWith('sqlite3.so') -and $Case -eq 'empty') { continue }
                $stream = $entry.Open()
                try {
                    [byte[]]$header = 127,69,76,70,2,1,1,0,0,0,0,0,0,0,0,0,3,0,183,0
                    if ($Case -eq 'wrong-abi' -and $name.EndsWith('sqlite3.so')) { $header[18] = 62 }
                    $stream.Write($header,0,$header.Length)
                } finally { $stream.Dispose() }
            }
        } finally { $zip.Dispose() }
    } finally { $output.Dispose() }
}

# Scope this stub to the test script. No device calls or package installation.
function adb {
    Set-Variable -Name LASTEXITCODE -Value 0 -Scope 1
    switch ($args -join ' ') {
        'get-state' { return 'device' }
        'shell getprop ro.build.version.sdk' { return '31' }
        'shell getprop ro.product.cpu.abilist' { return 'arm64-v8a,armeabi-v7a' }
        'shell pm path com.theohowie.heracles' { return $fixturePackagePath }
        'shell sha256sum /data/app/~~abc-123==/com.theohowie.heracles-abc==/base.apk' { return "$fixtureDeviceHash  base.apk" }
        default { throw 'Unexpected adb invocation' }
    }
}
try {
    $checkApk = { & (Join-Path $tool 'check_hsr_apk.ps1') -Apk $fixture }
    $checkDevice = { & (Join-Path $tool 'check_hsr_device.ps1') -ExpectedApk $fixture }
    foreach ($case in 'missing','duplicate','empty','wrong-abi') {
        Write-HsrZipFixture $case
        Assert-HsrRejected $checkApk 'libsqlite3.so'
    }
    Write-HsrZipFixture 'valid-header'
    & $checkApk | Out-Null
    $fixturePackagePath = 'package:/data/app/~~abc-123==/com.theohowie.heracles-abc==/base.apk'
    $fixtureDeviceHash = (Get-FileHash -LiteralPath $fixture -Algorithm SHA256).Hash.ToLowerInvariant()
    & $checkDevice | Out-Null
    $fixtureDeviceHash = '0' * 64
    Assert-HsrRejected $checkDevice 'does not match'
    $fixturePackagePath += "`npackage:/data/app/split.apk"
    Assert-HsrRejected $checkDevice 'split APK'
    Write-Output '8 archive and device-check fixtures passed. No Android runtime was used.'
} finally { Remove-Item -LiteralPath $fixture }
