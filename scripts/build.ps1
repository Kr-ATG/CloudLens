# CloudLens 构建脚本
# 需要：Visual Studio Build Tools（C++ 工作负载）、Rust stable、Flutter 3.50+、LLVM、WinFsp 2.1
$ErrorActionPreference = 'Stop'

$root = Split-Path -Parent $PSScriptRoot

function Find-Flutter {
    $candidates = @(
        'C:\AI\DevTools\flutter\bin\flutter.bat',
        "$env:LOCALAPPDATA\Programs\flutter\bin\flutter.bat",
        'C:\flutter\bin\flutter.bat'
    )
    foreach ($path in $candidates) {
        if (Test-Path $path) { return $path }
    }
    $cmd = Get-Command flutter -ErrorAction SilentlyContinue
    if ($cmd) { return $cmd.Source }
    throw '找不到 Flutter SDK，请先安装 Flutter 3.50+ 或修改本脚本中的路径。'
}

$flutter = Find-Flutter
$cargo = Join-Path $env:USERPROFILE '.cargo\bin\cargo.exe'
if (-not (Test-Path $cargo)) { throw '找不到 cargo，请先安装 Rust stable（x86_64-pc-windows-msvc）。' }

$vswhere = Join-Path ${env:ProgramFiles(x86)} 'Microsoft Visual Studio\Installer\vswhere.exe'
if (-not (Test-Path $vswhere)) { throw '找不到 Visual Studio Installer，请安装 VS Build Tools 2022（C++ 工作负载）。' }
$vsInstall = & $vswhere -latest -products * -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath
if (-not $vsInstall) { throw '没有找到带 C++ 工具的 Visual Studio 安装。' }
$vcvars = Join-Path $vsInstall 'VC\Auxiliary\Build\vcvars64.bat'

$libclang = 'C:\Program Files\LLVM\bin'
if (-not (Test-Path (Join-Path $libclang 'libclang.dll'))) {
    throw '找不到 libclang.dll，请安装 LLVM（winget install LLVM.LLVM），或修改脚本中的 LIBCLANG_PATH。'
}

Write-Host '==> 构建 Rust 引擎（release）' -ForegroundColor Cyan
$engineCmd = 'call "{0}" >nul && set "LIBCLANG_PATH={1}" && "{2}" build --release --manifest-path "{3}"' -f $vcvars, $libclang, $cargo, (Join-Path $root 'engine\Cargo.toml')
cmd /d /s /c $engineCmd
if ($LASTEXITCODE -ne 0) { throw "Rust 引擎构建失败（exit $LASTEXITCODE）" }

Write-Host '==> 构建 Flutter Windows 应用（release）' -ForegroundColor Cyan
Push-Location (Join-Path $root 'app')
try {
    & $flutter build windows --release
    if ($LASTEXITCODE -ne 0) { throw "Flutter 构建失败（exit $LASTEXITCODE）" }
} finally {
    Pop-Location
}

$release = Join-Path $root 'app\build\windows\x64\runner\Release'
$engineExe = Join-Path $root 'engine\target\release\cloudlens-engine.exe'
Copy-Item $engineExe $release -Force

$winfspDll = Join-Path ${env:ProgramFiles(x86)} 'WinFsp\bin\winfsp-x64.dll'
if (-not (Test-Path $winfspDll)) { throw '找不到 winfsp-x64.dll，请先安装 WinFsp 2.1。' }
Copy-Item $winfspDll $release -Force

$dist = Join-Path $root 'dist\CloudLens'
if (Test-Path $dist) { Remove-Item $dist -Recurse -Force }
New-Item -ItemType Directory -Force -Path $dist | Out-Null
Copy-Item (Join-Path $release '*') $dist -Recurse -Force

$zip = Join-Path $root 'dist\CloudLens-portable.zip'
if (Test-Path $zip) { Remove-Item $zip -Force }
Compress-Archive -Path (Join-Path $dist '*') -DestinationPath $zip

Write-Host "==> 完成：$dist" -ForegroundColor Green
Write-Host "    便携包：$zip" -ForegroundColor Green
