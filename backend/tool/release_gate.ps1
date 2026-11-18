# Heracles 1.0.0-release 发布门禁（一键跑，产出可留档的证据文件）
#
# 用法（PowerShell）：
#   powershell -File tool\release_gate.ps1               # 后端 + app analyze + debug APK
#   powershell -File tool\release_gate.ps1 -WithAppTests # 额外跑一组已绿的 app 测试
#   powershell -File tool\release_gate.ps1 -WithKey      # 额外跑真 Key 冒烟（E4）
#   powershell -File tool\release_gate.ps1 -SkipApk      # 跳过 APK 构建
#
# 纪律（本机踩过的坑）：
# · 同一时刻只允许一个 flutter 进程 ⇒ 本脚本全程串行；
# · Gradle/flutter 会"假成功" ⇒ 退出码与日志成功标记两样都查；
# · 退出码经管道会被 stderr 噪音污染 ⇒ 判成败以日志文本为准。
param(
  [switch]$WithAppTests,
  [switch]$WithKey,
  [switch]$SkipApk,
  [switch]$SkipBackend
)

$ErrorActionPreference = 'Continue'
$root = Split-Path -Parent $PSScriptRoot
$repo = Split-Path -Parent $root
$stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
$outDir = Join-Path $repo '.dshwork\staging\release-gate'
New-Item -ItemType Directory -Force -Path $outDir | Out-Null
$log = Join-Path $outDir ("gate-" + $stamp + ".txt")

$results = New-Object System.Collections.Generic.List[object]

function Add-Result([string]$name, [string]$status, [string]$detail) {
  $results.Add([pscustomobject]@{ Name = $name; Status = $status; Detail = $detail }) | Out-Null
  $line = ('[{0}] {1} — {2}' -f $status, $name, $detail)
  Write-Host $line
  Add-Content -Path $log -Value $line -Encoding UTF8
}

function Run-Gate([string]$name, [string]$workDir, [string]$exe, [string[]]$argList, [string]$passPattern) {
  $sw = [Diagnostics.Stopwatch]::StartNew()
  Push-Location $workDir
  try {
    $text = & $exe @argList 2>&1 | Out-String
    $code = $LASTEXITCODE
  } finally {
    Pop-Location
    $sw.Stop()
  }
  Add-Content -Path $log -Value ('===== ' + $name + ' (exit=' + $code + ', ' + [int]$sw.Elapsed.TotalSeconds + 's) =====') -Encoding UTF8
  Add-Content -Path $log -Value $text -Encoding UTF8

  $ok = ($code -eq 0)
  if ($passPattern -and $passPattern.Length -gt 0) {
    $ok = $ok -and ($text -match $passPattern)
  }
  if ($ok) {
    Add-Result $name 'PASS' ([string][int]$sw.Elapsed.TotalSeconds + 's')
  } else {
    Add-Result $name 'FAIL' ('exit=' + $code + '；详见 ' + $log)
  }
}

Add-Content -Path $log -Value ('Heracles 1.0.0-release 门禁 @ ' + (Get-Date -Format 'yyyy-MM-dd HH:mm:ss')) -Encoding UTF8
Add-Content -Path $log -Value ('仓库：' + $repo) -Encoding UTF8

if (-not $SkipBackend) {
  Run-Gate 'backend dart analyze' $root 'dart' @('analyze') 'No issues found'
  Run-Gate 'backend dart test' $root 'dart' @('test') 'All tests passed'
}

Run-Gate 'app flutter analyze' (Join-Path $repo 'app') 'flutter' @('analyze') 'No issues found'

if ($WithAppTests) {
  $appTests = @(
    'test\widget_test.dart',
    'test\reasoning_switch_test.dart',
    'test\session_guard_test.dart',
    'test\capability_wiring_test.dart',
    'test\general_workflow_app_test.dart',
    'test\stream_render_test.dart',
    'test\automation_runner_test.dart',
    'test\automation_schedule_math_test.dart'
  )
  foreach ($t in $appTests) {
    Run-Gate ('app ' + $t) (Join-Path $repo 'app') 'flutter' @('test', $t) 'All tests passed'
  }
} else {
  Add-Result 'app flutter test（已绿子集）' 'SKIP' '未加 -WithAppTests'
}

if (-not $SkipApk) {
  Run-Gate 'flutter build apk --debug' (Join-Path $repo 'app') 'flutter' @('build', 'apk', '--debug', '--target-platform', 'android-arm64') 'Built'
  $apk = Join-Path $repo 'app\build\app\outputs\flutter-apk\app-debug.apk'
  if (Test-Path $apk) {
    $hash = (Get-FileHash $apk -Algorithm SHA256).Hash
    $size = (Get-Item $apk).Length
    Add-Result 'APK 产物' 'INFO' ('{0} B / SHA-256 {1}' -f $size, $hash)
  } else {
    Add-Result 'APK 产物' 'FAIL' '构建后找不到 app-debug.apk'
  }
} else {
  Add-Result 'flutter build apk' 'SKIP' '-SkipApk'
}

if ($WithKey) {
  Run-Gate 'real key smoke（E4）' $root 'dart' @('tool\real_key_smoke.dart') '结论：✅ 通过'
} else {
  Add-Result 'real key smoke（E4）' 'SKIP' '未加 -WithKey（需要 HERACLES_CLI_* 或命令行传参）'
}

$adb = Get-Command adb -ErrorAction SilentlyContinue
if ($adb) {
  $devices = (& adb devices) 2>&1 | Out-String
  $hasDevice = ($devices -match '\r?\n[0-9A-Za-z]+\s+device')
  if ($hasDevice) {
    Add-Result '真机（E3）' 'INFO' '检测到已连接设备；B2/B3/B6 仍需人工按审计清单执行'
  } else {
    Add-Result '真机（E3）' 'SKIP' 'adb 无已连接设备'
  }
} else {
  Add-Result '真机（E3）' 'SKIP' '找不到 adb'
}

$fail = @($results | Where-Object { $_.Status -eq 'FAIL' })
$summary = if ($fail.Count -eq 0) { 'AUTO-GATES: PASS' } else { 'AUTO-GATES: FAIL (' + $fail.Count + ' 项)' }
Write-Host ''
Write-Host $summary
Add-Content -Path $log -Value $summary -Encoding UTF8
Write-Host ('证据文件：' + $log)

if ($fail.Count -gt 0) { exit 1 }
exit 0