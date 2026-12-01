# 构建 Microsoft Store 提交包（CloudLens-Store-<版本>.msix）
#
# Store 版与普通 MSIX 的区别：
#   - Identity Name / Publisher / PublisherDisplayName / DisplayName 使用 Partner Center 的值
#   - 安装目录写入 store.marker：应用隐藏「一键安装 WinFsp」，改为引导手动安装
#   - 不打包 WinFsp 的 MSI（Store 政策不允许应用自带内核驱动安装器）
#   - 用与 Publisher 同 Subject 的本地开发证书签名；提交后由 Microsoft Store 重新签名
#
# 用法：
#   powershell -ExecutionPolicy Bypass -File scripts\build-store-msix.ps1 `
#     -IdentityName "12345KrATG.CloudLens" `
#     -Publisher "CN=01234567-89ab-cdef-0123-456789abcdef" `
#     -PublisherDisplayName "Kr-ATG" `
#     -DisplayName "CloudLens 云镜"

param(
    [Parameter(Mandatory = $true)][string]$IdentityName,
    [Parameter(Mandatory = $true)][string]$Publisher,
    [Parameter(Mandatory = $true)][string]$PublisherDisplayName,
    [string]$DisplayName = 'CloudLens 云镜',
    [string]$Version,
    [switch]$SkipAppBuild
)

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot

if (-not $Version) {
    $match = [regex]::Match((Get-Content (Join-Path $root 'app\pubspec.yaml') -Raw), '(?m)^version:\s*([0-9]+\.[0-9]+\.[0-9]+)')
    if (-not $match.Success) { throw '无法从 app\pubspec.yaml 读取版本号。' }
    $Version = $match.Groups[1].Value
}

$appDir = Join-Path $root 'dist\CloudLens'
if (-not $SkipAppBuild) {
    Write-Host '==> 构建应用（Store 版需要重新编译 store.marker 相关 UI）' -ForegroundColor Cyan
    & powershell -ExecutionPolicy Bypass -File (Join-Path $PSScriptRoot 'build.ps1') -SkipInstaller
    if ($LASTEXITCODE -ne 0) { throw "build.ps1 失败（exit $LASTEXITCODE）" }
} elseif (-not (Test-Path (Join-Path $appDir 'cloudlens.exe'))) {
    throw '找不到 dist\CloudLens\cloudlens.exe，请先运行 scripts\build.ps1 -SkipInstaller。'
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

$msixRoot = Join-Path $root 'dist\msix'
$stage = Join-Path $msixRoot 'stage-store'
if (Test-Path $stage) { Remove-Item $stage -Recurse -Force }
New-Item -ItemType Directory -Force -Path $stage | Out-Null

Write-Host '==> 组装 Store 包（不含 WinFsp MSI）' -ForegroundColor Cyan
Copy-Item (Join-Path $appDir '*') $stage -Recurse -Force
Remove-Item (Join-Path $stage 'installers') -Recurse -Force -ErrorAction SilentlyContinue
Copy-Item (Join-Path $root 'msix\Assets') (Join-Path $stage 'Assets') -Recurse -Force
Set-Content -Path (Join-Path $stage 'package.marker') -Value 'msix' -Encoding ASCII
Set-Content -Path (Join-Path $stage 'store.marker') -Value 'microsoft-store' -Encoding ASCII

$manifest = [IO.File]::ReadAllText((Join-Path $root 'msix\AppxManifest.Store.xml'), [Text.Encoding]::UTF8)
$manifest = $manifest.Replace('__STORE_IDENTITY_NAME__', $IdentityName)
$manifest = $manifest.Replace('__STORE_PUBLISHER__', $Publisher)
$manifest = $manifest.Replace('__STORE_PUBLISHER_DISPLAY_NAME__', $PublisherDisplayName)
$manifest = $manifest.Replace('__STORE_DISPLAY_NAME__', $DisplayName)
$manifest = [regex]::Replace($manifest, '(<Identity[^>]*?Version=")[0-9.]+(")', '${1}' + $Version + '.0${2}')
[IO.File]::WriteAllText((Join-Path $stage 'AppxManifest.xml'), $manifest, (New-Object System.Text.UTF8Encoding($true)))

Write-Host '==> 编译右键菜单扩展' -ForegroundColor Cyan
$vsInstall = & 'C:\Program Files (x86)\Microsoft Visual Studio\Installer\vswhere.exe' -latest -products * -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath
$vcvars = Join-Path $vsInstall 'VC\Auxiliary\Build\vcvars64.bat'
$shellOut = Join-Path $msixRoot 'shell-build-store'
if (Test-Path $shellOut) { Remove-Item $shellOut -Recurse -Force }
New-Item -ItemType Directory -Force -Path $shellOut | Out-Null
$clCmd = 'call "{0}" >nul && cd /d "{1}" && cl /nologo /LD /O2 /EHsc /utf-8 /DUNICODE /D_UNICODE "{2}" /Fe:"{3}\cloudlens-shell.dll" /Fo:"{3}\\" /link /DEF:"{4}" ole32.lib shell32.lib shlwapi.lib user32.lib' -f `
    $vcvars, $shellOut, (Join-Path $root 'shell_ext\cloudlens_shell.cpp'), $shellOut, (Join-Path $root 'shell_ext\cloudlens_shell.def')
cmd /d /s /c $clCmd
if ($LASTEXITCODE -ne 0) { throw "cloudlens-shell.dll 编译失败（exit $LASTEXITCODE）" }
Copy-Item (Join-Path $shellOut 'cloudlens-shell.dll') $stage -Force

$makeappx = Find-SdkTool 'makeappx.exe'
$msix = Join-Path $root "dist\CloudLens-Store-${Version}.msix"
if (Test-Path $msix) { Remove-Item $msix -Force }
& $makeappx pack /d $stage /p $msix /o
if ($LASTEXITCODE -ne 0) { throw "makeappx 失败（exit $LASTEXITCODE）" }

Write-Host '==> 用本地开发证书签名（Store 会重新签名）' -ForegroundColor Cyan
$certDir = Join-Path $msixRoot 'store-cert'
New-Item -ItemType Directory -Force -Path $certDir | Out-Null
$pfx = Join-Path $certDir 'store-dev.pfx'
$pwdFile = Join-Path $certDir 'password.txt'
if (-not (Test-Path $pfx)) {
    $password = [guid]::NewGuid().ToString('N')
    [IO.File]::WriteAllText($pwdFile, $password, (New-Object System.Text.UTF8Encoding($false)))
    $secure = ConvertTo-SecureString $password -AsPlainText -Force
    $cert = New-SelfSignedCertificate -Type CodeSigningCert -Subject $Publisher `
        -KeyUsage DigitalSignature -FriendlyName 'CloudLens Store Dev' `
        -CertStoreLocation 'Cert:\CurrentUser\My' -NotAfter (Get-Date).AddYears(3) `
        -KeyExportPolicy Exportable
    Export-PfxCertificate -Cert $cert -FilePath $pfx -Password $secure | Out-Null
}
$password = (Get-Content $pwdFile -Raw).Trim()
$signtool = Find-SdkTool 'signtool.exe'
& $signtool sign /fd SHA256 /f $pfx /p $password $msix
if ($LASTEXITCODE -ne 0) { throw "signtool 失败（exit $LASTEXITCODE）" }

Write-Host "==> 完成：$msix" -ForegroundColor Green
Write-Host '    把这个 .msix 上传到 Partner Center 的 Packages 页面；Store 会重新签名。' -ForegroundColor Green
