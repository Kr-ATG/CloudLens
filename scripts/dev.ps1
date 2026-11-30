# CloudLens 开发模式：构建 debug 引擎并启动 Flutter
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$flutter = 'C:\AI\DevTools\flutter\bin\flutter.bat'
if (-not (Test-Path $flutter)) { $flutter = (Get-Command flutter).Source }
$cargo = Join-Path $env:USERPROFILE '.cargo\bin\cargo.exe'
$vswhere = Join-Path ${env:ProgramFiles(x86)} 'Microsoft Visual Studio\Installer\vswhere.exe'
$vsInstall = & $vswhere -latest -products * -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath
$vcvars = Join-Path $vsInstall 'VC\Auxiliary\Build\vcvars64.bat'
$libclang = 'C:\Program Files\LLVM\bin'

Write-Host '==> 构建 Rust 引擎（debug）' -ForegroundColor Cyan
$engineCmd = 'call "{0}" >nul && set "LIBCLANG_PATH={1}" && "{2}" build --manifest-path "{3}"' -f $vcvars, $libclang, $cargo, (Join-Path $root 'engine\Cargo.toml')
cmd /d /s /c $engineCmd
if ($LASTEXITCODE -ne 0) { throw "Rust 引擎构建失败（exit $LASTEXITCODE）" }

$winfspDll = Join-Path ${env:ProgramFiles(x86)} 'WinFsp\bin\winfsp-x64.dll'
if (Test-Path $winfspDll) {
    Copy-Item $winfspDll (Join-Path $root 'engine\target\debug') -Force
}

Push-Location (Join-Path $root 'app')
try {
    & $flutter run -d windows
} finally {
    Pop-Location
}
