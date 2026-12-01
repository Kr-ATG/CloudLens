; CloudLens 云镜 —— 中文 MSIX 安装器
;
; 双击 MSIX 会弹出 Windows 自带的英文 App Installer 对话框；这个安装器
; 用中文界面静默安装 MSIX（主包，含「上传到 / 设置为自动同步」子菜单），
; 并自动导入自签名证书。
;
; 由 scripts\build-msix-installer.ps1 调用：
;   ISCC.exe /DMyAppVersion=1.2.4 installer-msix.iss

#ifndef MyAppVersion
  #define MyAppVersion "1.2.4"
#endif

#define MyAppName "CloudLens 云镜"
#define MyAppPublisher "Kr-ATG"
#define MyAppURL "https://github.com/Kr-ATG/CloudLens"

[Setup]
; 独立于普通安装版的 AppId，避免和 CloudLens-Setup 冲突
AppId={{C9F2A6D4-7B31-4E58-9A0C-2D6E8F1B3A47}
AppName={#MyAppName}
AppVersion={#MyAppVersion}
AppVerName={#MyAppName} {#MyAppVersion}
AppPublisher={#MyAppPublisher}
AppPublisherURL={#MyAppURL}
AppSupportURL={#MyAppURL}/issues
AppUpdatesURL={#MyAppURL}/releases
DefaultDirName={autopf}\CloudLens
DisableDirPage=yes
DisableWelcomePage=yes
DisableReadyPage=yes
DisableProgramGroupPage=yes
CreateAppDir=no
Uninstallable=no
PrivilegesRequired=admin
WizardStyle=modern
WizardImageFile=installer\wizard-large-100.png,installer\wizard-large-150.png,installer\wizard-large-200.png
WizardSmallImageFile=installer\wizard-small-100.png,installer\wizard-small-150.png,installer\wizard-small-200.png
OutputDir=..\dist
OutputBaseFilename=CloudLens-MSIX-Setup-{#MyAppVersion}
SetupIconFile=..\app\windows\runner\resources\app_icon.ico
Compression=lzma2/max
SolidCompression=yes
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
CloseApplications=no
RestartApplications=no

[Languages]
Name: "chinesesimplified"; MessagesFile: "lang\ChineseSimplified.isl"

[Files]
Source: "..\dist\CloudLens-{#MyAppVersion}.msix"; DestDir: "{tmp}"; Flags: deleteafterinstall
Source: "..\dist\CloudLens-{#MyAppVersion}.cer"; DestDir: "{tmp}"; Flags: deleteafterinstall
Source: "msix-install.ps1"; DestDir: "{tmp}"; Flags: deleteafterinstall

[Run]
Filename: "powershell.exe"; Parameters: "-NoProfile -ExecutionPolicy Bypass -File ""{tmp}\msix-install.ps1"" -Version ""{#MyAppVersion}"""; StatusMsg: "正在安装 CloudLens 云镜（导入证书 + 安装 MSIX）..."; Flags: runhidden waituntilterminated
Filename: "explorer.exe"; Parameters: "shell:AppsFolder\KrATG.CloudLens_0j32qfzgxm9sa!App"; Description: "运行 CloudLens 云镜"; Flags: postinstall nowait skipifsilent
