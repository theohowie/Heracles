[CmdletBinding()]
param([Parameter(Mandatory=$true)][string]$Apk)
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.IO.Compression.FileSystem
$path = (Resolve-Path -LiteralPath $Apk).Path
$archive = [IO.Compression.ZipFile]::OpenRead($path)
try {
    # A fresh debug APK should include the Flutter kernel and Android native
    # assets. Read the ELF headers directly without extracting the archive.
    foreach ($name in @(
        'AndroidManifest.xml',
        'classes.dex',
        'assets/flutter_assets/kernel_blob.bin',
        'lib/arm64-v8a/libflutter.so',
        'lib/arm64-v8a/libsqlite3.so'
    )) {
        $matchesByName = @($archive.Entries | Where-Object { $_.FullName -ceq $name })
        if ($matchesByName.Count -ne 1 -or $matchesByName[0].Length -eq 0) {
            throw "Missing, duplicate or empty APK entry $name"
        }
        $entry = $matchesByName[0]
        if ($name.EndsWith('.so')) {
            $reader = [IO.BinaryReader]::new($entry.Open())
            try { $header = $reader.ReadBytes(20) } finally { $reader.Dispose() }
            # ELF64, little endian, ET_DYN, EM_AARCH64
            if ($header.Length -lt 20 -or
                [BitConverter]::ToString($header,0,6) -ne '7F-45-4C-46-02-01' -or
                [BitConverter]::ToString($header,16,4) -ne '03-00-B7-00') {
                throw "Expected an ARM64 ELF shared library in $name"
            }
        }
        Write-Output "$name $($entry.Length) bytes"
    }
} finally { $archive.Dispose() }
$hash = (Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash
Write-Output "Debug APK structure checked. SHA256 $hash"
