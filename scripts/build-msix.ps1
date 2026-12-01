# CloudLens MSIX 打包脚本
#
# 用法：
#   powershell -ExecutionPolicy Bypass -File scripts\build-msix.ps1
#   powershell -ExecutionPolicy Bypass -File scripts\build-msix.ps1 -Install
#
# 产物：
#   dist\CloudLens-<版本>.msix        签名后的安装包
#   dist\CloudLens-<版本>.cer         自签名证书（安装时导入受信任人）
#   dist\install-msix.ps1             一键安装脚本（管理员运行）
#   dist\uninstall-msix.ps1           卸载脚本
#
# 说明：MSIX 里的 cloudlens-shell.dll 实现 Win11 新版右键菜单
# （IExplorerCommand），由系统的 COM surrogate 加载。

param(
    [string]$Version,
    [switch]$SkipAppBuild,
    [switch]$NoSign,
    [switch]$Install
)

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$utf8Bom = New-Object System.Text.UTF8Encoding($true)

function Write-Step([string]$text) {
    Write-Host "==> $text" -ForegroundColor Cyan
}

function Find-VcVars {
    $vswhere = Join-Path ${env:ProgramFiles(x86)} 'Microsoft Visual Studio\Installer\vswhere.exe'
    if (-not (Test-Path $vswhere)) { throw '找不到 Visual Studio Installer（需要 VS Build Tools 2022）。' }
    $install = & $vswhere -latest -products * -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath
    if (-not $install) { throw '没有找到带 C++ 工具的 Visual Studio。' }
    $vcvars = Join-Path $install 'VC\Auxiliary\Build\vcvars64.bat'
    if (-not (Test-Path $vcvars)) { throw "找不到 vcvars64.bat：$vcvars" }
    return $vcvars
}

function Find-SdkTool([string]$name) {
    $bins = Get-ChildItem 'C:\Program Files (x86)\Windows Kits\10\bin' -Directory -ErrorAction SilentlyContinue |
        Sort-Object Name -Descending
    foreach ($bin in $bins) {
        $path = Join-Path $bin.FullName "x64\$name"
        if (Test-Path $path) { return $path }
    }
    $cmd = Get-Command $name -ErrorAction SilentlyContinue
    if ($cmd) { return $cmd.Source }
    throw "找不到 $name，请安装 Windows SDK。"
}

function Get-AppVersion {
    param([string]$Pubspec)
    $match = [regex]::Match((Get-Content $Pubspec -Raw), '(?m)^version:\s*([0-9]+\.[0-9]+\.[0-9]+)')
    if (-not $match.Success) { throw "无法从 $Pubspec 读取 version。" }
    return $match.Groups[1].Value
}

if (-not $Version) {
    $Version = Get-AppVersion (Join-Path $root 'app\pubspec.yaml')
}
Write-Step "CloudLens MSIX $Version"

$appDir = Join-Path $root 'dist\CloudLens'
if (-not (Test-Path (Join-Path $appDir 'cloudlens.exe'))) {
    if ($SkipAppBuild) { throw "找不到 dist\CloudLens\cloudlens.exe，请先运行 scripts\build.ps1。" }
    Write-Step '先构建应用（build.ps1 -SkipInstaller）'
    & powershell -ExecutionPolicy Bypass -File (Join-Path $PSScriptRoot 'build.ps1') -SkipInstaller
    if ($LASTEXITCODE -ne 0) { throw "build.ps1 失败（exit $LASTEXITCODE）" }
}

$msixRoot = Join-Path $root 'dist\msix'
$stage = Join-Path $msixRoot 'stage'
if (Test-Path $stage) { Remove-Item $stage -Recurse -Force }
New-Item -ItemType Directory -Force -Path $stage | Out-Null

Write-Step '组装 MSIX 文件'
Copy-Item (Join-Path $appDir '*') $stage -Recurse -Force
Copy-Item (Join-Path $root 'msix\Assets') (Join-Path $stage 'Assets') -Recurse -Force

# 应用内据此识别「MSIX 包」，隐藏旧的 HKCU 右键菜单开关
Set-Content -Path (Join-Path $stage 'package.marker') -Value 'msix' -Encoding ASCII

$manifestPath = Join-Path $root 'msix\AppxManifest.xml'
$manifest = [IO.File]::ReadAllText($manifestPath, [Text.Encoding]::UTF8)
$replacement = '${1}' + $Version + '.0${2}'
$manifest = [regex]::Replace($manifest, '(<Identity[^>]*?Version=")[0-9.]+(")', $replacement)
[IO.File]::WriteAllText((Join-Path $stage 'AppxManifest.xml'), $manifest, $utf8Bom)

Write-Step '编译新版右键菜单扩展（cloudlens-shell.dll）'
$vcvars = Find-VcVars
$shellOut = Join-Path $msixRoot 'shell-build'
if (Test-Path $shellOut) { Remove-Item $shellOut -Recurse -Force }
New-Item -ItemType Directory -Force -Path $shellOut | Out-Null
$clCmd = 'call "{0}" >nul && cd /d "{1}" && cl /nologo /LD /O2 /EHsc /utf-8 /DUNICODE /D_UNICODE "{2}" /Fe:"{3}\cloudlens-shell.dll" /Fo:"{3}\\" /link /DEF:"{4}" ole32.lib shell32.lib shlwapi.lib user32.lib' -f `
    $vcvars, $shellOut, (Join-Path $root 'shell_ext\cloudlens_shell.cpp'), $shellOut, (Join-Path $root 'shell_ext\cloudlens_shell.def')
cmd /d /s /c $clCmd
if ($LASTEXITCODE -ne 0) { throw "cloudlens-shell.dll 编译失败（exit $LASTEXITCODE）" }
Copy-Item (Join-Path $shellOut 'cloudlens-shell.dll') $stage -Force

Write-Step '打包 .msix'
$makeappx = Find-SdkTool 'makeappx.exe'
$msix = Join-Path $root "dist\CloudLens-${Version}.msix"
if (Test-Path $msix) { Remove-Item $msix -Force }
& $makeappx pack /d $stage /p $msix /o
if ($LASTEXITCODE -ne 0) { throw "makeappx 失败（exit $LASTEXITCODE）" }

$cerOut = Join-Path $root "dist\CloudLens-${Version}.cer"
if (-not $NoSign) {
    Write-Step '签名（自签名证书）'
    $signtool = Find-SdkTool 'signtool.exe'
    $certDir = Join-Path $msixRoot 'cert'
    New-Item -ItemType Directory -Force -Path $certDir | Out-Null
    $pfx = Join-Path $certDir 'CloudLens.pfx'
    $cer = Join-Path $certDir 'CloudLens.cer'
    $pwdFile = Join-Path $certDir 'password.txt'
    if (-not (Test-Path $pfx)) {
        $password = [guid]::NewGuid().ToString('N')
        [IO.File]::WriteAllText($pwdFile, $password, (New-Object System.Text.UTF8Encoding($false)))
        $secure = ConvertTo-SecureString $password -AsPlainText -Force
        $cert = New-SelfSignedCertificate -Type CodeSigningCert -Subject 'CN=CloudLens' `
            -KeyUsage DigitalSignature -FriendlyName 'CloudLens MSIX' `
            -CertStoreLocation 'Cert:\CurrentUser\My' -NotAfter (Get-Date).AddYears(10) `
            -KeyExportPolicy Exportable
        Export-PfxCertificate -Cert $cert -FilePath $pfx -Password $secure | Out-Null
        Export-Certificate -Cert $cert -FilePath $cer | Out-Null
    }
    $password = (Get-Content $pwdFile -Raw).Trim()
    & $signtool sign /fd SHA256 /f $pfx /p $password $msix
    if ($LASTEXITCODE -ne 0) { throw "signtool 签名失败（exit $LASTEXITCODE）" }
    Copy-Item $cer $cerOut -Force
}

Write-Step '打包自动同步扩展包（第二个 MSIX）'
$syncStage = Join-Path $msixRoot 'stage-sync'
if (Test-Path $syncStage) { Remove-Item $syncStage -Recurse -Force }
New-Item -ItemType Directory -Force -Path $syncStage | Out-Null
Copy-Item (Join-Path $appDir 'cloudlens-engine.exe') $syncStage -Force
Copy-Item (Join-Path $shellOut 'cloudlens-shell.dll') $syncStage -Force
Copy-Item (Join-Path $root 'msix\Assets') (Join-Path $syncStage 'Assets') -Recurse -Force
$syncManifest = [IO.File]::ReadAllText((Join-Path $root 'msix\AppxManifest.Sync.xml'), [Text.Encoding]::UTF8)
$syncManifest = [regex]::Replace($syncManifest, '(<Identity[^>]*?Version=")[0-9.]+(")', $replacement)
[IO.File]::WriteAllText((Join-Path $syncStage 'AppxManifest.xml'), $syncManifest, $utf8Bom)
$syncMsix = Join-Path $root "dist\CloudLens-Sync-${Version}.msix"
if (Test-Path $syncMsix) { Remove-Item $syncMsix -Force }
& $makeappx pack /d $syncStage /p $syncMsix /o
if ($LASTEXITCODE -ne 0) { throw "makeappx（同步包）失败（exit $LASTEXITCODE）" }
if (-not $NoSign) {
    & $signtool sign /fd SHA256 /f $pfx /p $password $syncMsix
    if ($LASTEXITCODE -ne 0) { throw "同步包签名失败（exit $LASTEXITCODE）" }
}

Write-Step '生成安装 / 卸载脚本'
$installScript = @"
# CloudLens MSIX 安装脚本（需要管理员权限）
`$ErrorActionPreference = 'Stop'
`$root = Split-Path -Parent `$MyInvocation.MyCommand.Path
`$cer = Join-Path `$root 'CloudLens-${Version}.cer'
`$msix = Join-Path `$root 'CloudLens-${Version}.msix'
`$principal = New-Object Security.Principal.WindowsPrincipal([Security.Principal.WindowsIdentity]::GetCurrent())
if (-not `$principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    throw '请以管理员身份运行此脚本（导入自签名证书需要管理员权限）。'
}
if (Test-Path `$cer) {
    Import-Certificate -FilePath `$cer -CertStoreLocation Cert:\LocalMachine\TrustedPeople | Out-Null
}
Add-AppxPackage -Path `$msix
`$sync = Join-Path `$root 'CloudLens-Sync-${Version}.msix'
if (Test-Path `$sync) { Add-AppxPackage -Path `$sync }
Write-Host 'CloudLens 已安装（主包 + 自动同步扩展包）。右键文件会看到「上传到 CloudLens 云盘」和「设置为自动同步」两个条目。' -ForegroundColor Green
"@
[IO.File]::WriteAllText((Join-Path $root 'dist\install-msix.ps1'), $installScript, $utf8Bom)

$uninstallScript = @"
# CloudLens MSIX 卸载脚本
Get-AppxPackage KrATG.CloudLens.Sync | Remove-AppxPackage
Get-AppxPackage KrATG.CloudLens | Remove-AppxPackage
Write-Host 'CloudLens 已卸载。' -ForegroundColor Green
"@
[IO.File]::WriteAllText((Join-Path $root 'dist\uninstall-msix.ps1'), $uninstallScript, $utf8Bom)

if ($Install) {
    Write-Step '安装到本机'
    & powershell -ExecutionPolicy Bypass -File (Join-Path $root 'dist\install-msix.ps1')
    if ($LASTEXITCODE -ne 0) { throw "安装失败（exit $LASTEXITCODE）" }
}

Write-Step "完成：$msix"
Write-Host "    证书：$cerOut" -ForegroundColor Green
Write-Host "    安装：dist\install-msix.ps1（管理员运行）" -ForegroundColor Green
