# CloudLens 构建脚本
# 需要：Visual Studio Build Tools（C++ 桌面开发）、Rust stable（x86_64-pc-windows-msvc）、Flutter 3.50+、LLVM
# 可选：WinFsp 2.1（已安装则直接取 winfsp-x64.dll；未安装则从 installers\ 里的官方 MSI 解包）
#       Inno Setup 6（生成单文件安装程序 CloudLens-Setup-<版本>.exe）
#
# 用法：
#   powershell -ExecutionPolicy Bypass -File scripts\build.ps1
#   powershell -ExecutionPolicy Bypass -File scripts\build.ps1 -SkipInstaller
param(
    [switch]$SkipInstaller
)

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

function Find-Iscc {
    $candidates = @(
        "$env:LOCALAPPDATA\Programs\Inno Setup 6\ISCC.exe",
        "${env:ProgramFiles(x86)}\Inno Setup 6\ISCC.exe",
        "$env:ProgramFiles\Inno Setup 6\ISCC.exe"
    )
    foreach ($path in $candidates) {
        if (Test-Path $path) { return $path }
    }
    $cmd = Get-Command ISCC.exe -ErrorAction SilentlyContinue
    if ($cmd) { return $cmd.Source }
    return $null
}

function Get-AppVersion {
    param([string]$Pubspec)
    $match = [regex]::Match((Get-Content $Pubspec -Raw), '(?m)^version:\s*([0-9]+\.[0-9]+\.[0-9]+)')
    if (-not $match.Success) { throw "无法从 $Pubspec 读取 version。" }
    return $match.Groups[1].Value
}

# 取 winfsp-x64.dll：优先用已安装的 WinFsp，否则从官方 MSI 管理安装解包
function Resolve-WinFspDll {
    param([string]$MsiPath, [string]$ScratchDir)

    $installed = Join-Path ${env:ProgramFiles(x86)} 'WinFsp\bin\winfsp-x64.dll'
    if (Test-Path $installed) {
        Write-Host "    使用已安装的 WinFsp：$installed"
        return $installed
    }

    if (-not $MsiPath) {
        throw '本机没有安装 WinFsp，installers\ 里也找不到 WinFsp-*.msi，无法打包 winfsp-x64.dll。'
    }

    Write-Host "    从 MSI 解包 winfsp-x64.dll：$MsiPath"
    if (Test-Path $ScratchDir) { Remove-Item $ScratchDir -Recurse -Force }
    New-Item -ItemType Directory -Force -Path $ScratchDir | Out-Null

    $proc = Start-Process msiexec.exe -ArgumentList @('/a', "`"$MsiPath`"", '/qn', "TARGETDIR=`"$ScratchDir`"") -Wait -PassThru
    if ($proc.ExitCode -ne 0) { throw "WinFsp MSI 解包失败（msiexec exit $($proc.ExitCode)）。" }

    $dll = Get-ChildItem $ScratchDir -Recurse -Filter 'winfsp-x64.dll' |
        Sort-Object Length -Descending | Select-Object -First 1
    if (-not $dll) { throw '解包后没有找到 winfsp-x64.dll。' }
    return $dll.FullName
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

$version = Get-AppVersion (Join-Path $root 'app\pubspec.yaml')
Write-Host "==> CloudLens $version" -ForegroundColor Cyan

$installerDir = Join-Path $root 'installers'
$msi = Get-ChildItem $installerDir -Filter 'WinFsp-*.msi' -ErrorAction SilentlyContinue |
    Sort-Object Name -Descending | Select-Object -First 1

Write-Host '==> 构建 Rust 引擎（release）' -ForegroundColor Cyan
$engineCmd = 'call "{0}" >nul && set "LIBCLANG_PATH={1}" && "{2}" build --release --manifest-path "{3}"' -f $vcvars, $libclang, $cargo, (Join-Path $root 'engine\Cargo.toml')
cmd /d /s /c $engineCmd
if ($LASTEXITCODE -ne 0) { throw "Rust 引擎构建失败（exit $LASTEXITCODE）" }

Write-Host '==> 准备 WebView2 构建依赖（nuget）' -ForegroundColor Cyan
if (-not (Get-Command nuget -ErrorAction SilentlyContinue)) {
    $nugetDir = Join-Path $env:LOCALAPPDATA 'CloudLens\tools'
    New-Item -ItemType Directory -Force -Path $nugetDir | Out-Null
    $nugetExe = Join-Path $nugetDir 'nuget.exe'
    if (-not (Test-Path $nugetExe)) {
        Invoke-WebRequest -Uri 'https://dist.nuget.org/win-x86-commandline/latest/nuget.exe' -OutFile $nugetExe
    }
    $env:PATH = "$nugetDir;$env:PATH"
}

Write-Host '==> 构建 Flutter Windows 应用（release）' -ForegroundColor Cyan
Push-Location (Join-Path $root 'app')
try {
    & $flutter build windows --release
    if ($LASTEXITCODE -ne 0) { throw "Flutter 构建失败（exit $LASTEXITCODE）" }
} finally {
    Pop-Location
}

Write-Host '==> 组装便携目录' -ForegroundColor Cyan
$release = Join-Path $root 'app\build\windows\x64\runner\Release'
$engineExe = Join-Path $root 'engine\target\release\cloudlens-engine.exe'
$dist = Join-Path $root 'dist\CloudLens'

if (Test-Path $dist) { Remove-Item $dist -Recurse -Force }
New-Item -ItemType Directory -Force -Path $dist | Out-Null
Copy-Item (Join-Path $release '*') $dist -Recurse -Force
Copy-Item $engineExe $dist -Force

$winfspDll = Resolve-WinFspDll -MsiPath ($(if ($msi) { $msi.FullName } else { $null })) -ScratchDir (Join-Path $root '_tmp\winfsp-extract')
Copy-Item $winfspDll $dist -Force

Copy-Item (Join-Path $root 'README.md') $dist -Force
Copy-Item (Join-Path $root 'LICENSE') $dist -Force
Copy-Item (Join-Path $root 'docs') (Join-Path $dist 'docs') -Recurse -Force

if ($msi) {
    $distInstallers = Join-Path $dist 'installers'
    New-Item -ItemType Directory -Force -Path $distInstallers | Out-Null
    Copy-Item $msi.FullName $distInstallers -Force
} else {
    Write-Warning 'installers\ 里没有 WinFsp MSI，便携包不会附带离线驱动安装包。'
}

Write-Host '==> 生成便携压缩包' -ForegroundColor Cyan
$zip = Join-Path $root 'dist\CloudLens-portable.zip'
if (Test-Path $zip) { Remove-Item $zip -Force }
# 连目录一起压缩：解压后得到 CloudLens\ 文件夹，而不是把一堆文件撒在当前目录
Compress-Archive -Path $dist -DestinationPath $zip -CompressionLevel Optimal

if (-not $SkipInstaller) {
    if (-not $msi) { throw '缺少 installers\WinFsp-*.msi，无法生成安装程序。' }

    $iscc = Find-Iscc
    if (-not $iscc) {
        Write-Warning '没有找到 Inno Setup 6（ISCC.exe），跳过安装程序。安装：winget install JRSoftware.InnoSetup'
    } else {
        # 内层安装包：真正的文件/快捷方式/卸载逻辑，运行时由外壳静默调用
        Write-Host '==> 编译内层安装包（Inno Setup）' -ForegroundColor Cyan
        $innerDir = Join-Path $root 'dist\_inner'
        if (Test-Path $innerDir) { Remove-Item $innerDir -Recurse -Force }
        New-Item -ItemType Directory -Force -Path $innerDir | Out-Null
        $isccArgs = @(
            "/DMyAppVersion=$version",
            "/DWinFspMsi=`"$($msi.Name)`"",
            "/DOutputDir=`"$innerDir`"",
            '/DOutputBaseName=CloudLens-Setup-inner',
            (Join-Path $PSScriptRoot 'installer.iss')
        )
        & $iscc @isccArgs
        if ($LASTEXITCODE -ne 0) { throw "内层安装包编译失败（exit $LASTEXITCODE）" }

        # 外壳：无边框自绘界面，把内层安装包嵌进 exe
        Write-Host '==> 编译安装器外壳（Rust）' -ForegroundColor Cyan
        $innerExe = Join-Path $innerDir 'CloudLens-Setup-inner.exe'
        $installerCmd = 'call "{0}" >nul && set "CLOUDLENS_INNER_SETUP={1}" && set "CLOUDLENS_VERSION={2}" && "{3}" build --release --manifest-path "{4}"' -f $vcvars, $innerExe, $version, $cargo, (Join-Path $root 'installer\Cargo.toml')
        cmd /d /s /c $installerCmd
        if ($LASTEXITCODE -ne 0) { throw "安装器外壳编译失败（exit $LASTEXITCODE）" }

        $setup = Join-Path $root "dist\CloudLens-Setup-$version.exe"
        if (Test-Path $setup) { Remove-Item $setup -Force }
        Copy-Item (Join-Path $root 'installer\target\release\cloudlens-setup.exe') $setup -Force
    }
}

Write-Host "==> 完成：$dist" -ForegroundColor Green
Write-Host "    便携包：$zip" -ForegroundColor Green
$setup = Join-Path $root "dist\CloudLens-Setup-$version.exe"
if (Test-Path $setup) { Write-Host "    安装包：$setup" -ForegroundColor Green }
