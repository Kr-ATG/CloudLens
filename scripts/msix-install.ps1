param(
    [string]$Version = '1.2.4'
)

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $MyInvocation.MyCommand.Path
$cer = Join-Path $root "CloudLens-$Version.cer"
$msix = Join-Path $root "CloudLens-$Version.msix"

$principal = New-Object Security.Principal.WindowsPrincipal([Security.Principal.WindowsIdentity]::GetCurrent())
if (-not $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    throw '需要管理员权限才能安装 MSIX 包。'
}

if (Test-Path $cer) {
    Import-Certificate -FilePath $cer -CertStoreLocation Cert:\LocalMachine\TrustedPeople | Out-Null
}

# 1.2.3 曾经拆成两个包，升级时把旧的同步扩展包移除
$oldSync = Get-AppxPackage KrATG.CloudLens.Sync
if ($oldSync) {
    Remove-AppxPackage $oldSync.PackageFullName
}

$target = [version]("$Version.0")
$main = Get-AppxPackage KrATG.CloudLens
if (-not $main -or $main.Version -lt $target) {
    Add-AppxPackage -Path $msix -ForceApplicationShutdown
}

Write-Host 'CloudLens 云镜安装完成。右键文件会看到「CloudLens 云镜」子菜单（上传到 / 设置为自动同步）。'
