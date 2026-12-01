# 构建中文 MSIX 安装器（CloudLens-MSIX-Setup-<版本>.exe）
#
# 用法：
#   powershell -ExecutionPolicy Bypass -File scripts\build-msix-installer.ps1
#   powershell -ExecutionPolicy Bypass -File scripts\build-msix-installer.ps1 -Version 1.2.4

param(
    [string]$Version
)

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot

if (-not $Version) {
    $match = [regex]::Match((Get-Content (Join-Path $root 'app\pubspec.yaml') -Raw), '(?m)^version:\s*([0-9]+\.[0-9]+\.[0-9]+)')
    if (-not $match.Success) { throw '无法从 app\pubspec.yaml 读取版本号。' }
    $Version = $match.Groups[1].Value
}

$msix = Join-Path $root "dist\CloudLens-$Version.msix"
$cer = Join-Path $root "dist\CloudLens-$Version.cer"
if (-not (Test-Path $msix)) { throw "找不到 $msix，请先运行 scripts\build-msix.ps1。" }
if (-not (Test-Path $cer)) { throw "找不到 $cer，请先运行 scripts\build-msix.ps1。" }

$isccCandidates = @(
    "$env:LOCALAPPDATA\Programs\Inno Setup 6\ISCC.exe",
    "${env:ProgramFiles(x86)}\Inno Setup 6\ISCC.exe",
    "$env:ProgramFiles\Inno Setup 6\ISCC.exe"
)
$iscc = $isccCandidates | Where-Object { Test-Path $_ } | Select-Object -First 1
if (-not $iscc) {
    $cmd = Get-Command ISCC.exe -ErrorAction SilentlyContinue
    if ($cmd) { $iscc = $cmd.Source }
}
if (-not $iscc) { throw '找不到 Inno Setup 6 的 ISCC.exe。' }

Write-Host "==> 构建中文 MSIX 安装器 $Version" -ForegroundColor Cyan
Push-Location $PSScriptRoot
try {
    & $iscc "/DMyAppVersion=$Version" (Join-Path $PSScriptRoot 'installer-msix.iss')
    if ($LASTEXITCODE -ne 0) { throw "ISCC 失败（exit $LASTEXITCODE）" }
} finally {
    Pop-Location
}

$output = Join-Path $root "dist\CloudLens-MSIX-Setup-$Version.exe"
if (-not (Test-Path $output)) { throw "没有生成 $output" }
Write-Host "==> 完成：$output" -ForegroundColor Green
