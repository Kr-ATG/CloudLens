; CloudLens 云镜 —— Inno Setup 6 安装包脚本（极简向导）
;
; 由 scripts\build.ps1 调用，不要直接双击编译：
;   ISCC.exe /DMyAppVersion=1.0.0 /DWinFspMsi=WinFsp-2.1.25156.msi installer.iss
;
; 向导只保留三步：选择位置 → 安装 → 完成（无欢迎页 / 许可页 / 就绪页 / 任务页）。
; 依赖目录结构（由 build.ps1 生成）：
;   ..\dist\CloudLens\            应用文件（cloudlens.exe / 引擎 / dll / data）
;   ..\dist\CloudLens\installers\ WinFsp 官方 MSI
;   installer\wizard-*.bmp        向导插图（单色，取自应用图标）

#ifndef MyAppVersion
  #define MyAppVersion "1.0.0"
#endif
#ifndef WinFspMsi
  #define WinFspMsi "WinFsp-2.1.25156.msi"
#endif
#ifndef OutputDir
  #define OutputDir "..\dist"
#endif
#ifndef OutputBaseName
  #define OutputBaseName "CloudLens-Setup-{#MyAppVersion}"
#endif

#define MyAppName "CloudLens 云镜"
#define MyAppShortName "CloudLens"
#define MyAppPublisher "Kr-ATG"
#define MyAppURL "https://github.com/Kr-ATG/CloudLens"
#define MyAppExeName "cloudlens.exe"

[Setup]
; AppId 固定不变：升级时沿用同一个安装位置与卸载项
AppId={{8E4C1B62-2F7D-4B5A-9C31-6D2E7A0F5B18}
AppName={#MyAppName}
AppVersion={#MyAppVersion}
AppVerName={#MyAppName} {#MyAppVersion}
AppPublisher={#MyAppPublisher}
AppPublisherURL={#MyAppURL}
AppSupportURL={#MyAppURL}/issues
AppUpdatesURL={#MyAppURL}/releases
DefaultDirName={autopf}\{#MyAppShortName}
DefaultGroupName={#MyAppName}
DisableProgramGroupPage=yes
DisableWelcomePage=yes
DisableReadyPage=yes
DisableDirPage=auto
WizardStyle=modern
WizardImageFile=installer\wizard-large-100.png,installer\wizard-large-150.png,installer\wizard-large-200.png
WizardSmallImageFile=installer\wizard-small-100.png,installer\wizard-small-150.png,installer\wizard-small-200.png
OutputDir={#OutputDir}
OutputBaseFilename={#OutputBaseName}
SetupIconFile=..\app\windows\runner\resources\app_icon.ico
UninstallDisplayIcon={app}\{#MyAppExeName}
Compression=lzma2/max
SolidCompression=yes
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
MinVersion=10.0
PrivilegesRequired=admin
CloseApplications=yes
RestartApplications=no
VersionInfoVersion={#MyAppVersion}
VersionInfoCompany={#MyAppPublisher}
VersionInfoDescription={#MyAppName} 安装程序
VersionInfoProductName={#MyAppShortName}
VersionInfoCopyright=MIT License

[Languages]
Name: "chinesesimplified"; MessagesFile: "lang\ChineseSimplified.isl"
Name: "english"; MessagesFile: "compiler:Default.isl"

[Files]
Source: "..\dist\CloudLens\{#MyAppExeName}"; DestDir: "{app}"; Flags: ignoreversion
Source: "..\dist\CloudLens\cloudlens-engine.exe"; DestDir: "{app}"; Flags: ignoreversion
Source: "..\dist\CloudLens\*.dll"; DestDir: "{app}"; Flags: ignoreversion
Source: "..\dist\CloudLens\data\*"; DestDir: "{app}\data"; Flags: ignoreversion recursesubdirs createallsubdirs
Source: "..\dist\CloudLens\LICENSE"; DestDir: "{app}"; Flags: ignoreversion
; WinFsp 官方安装包：只在系统缺少驱动时解压并安装
Source: "..\dist\CloudLens\installers\{#WinFspMsi}"; DestDir: "{tmp}"; Flags: dontcopy

[Icons]
Name: "{group}\{#MyAppName}"; Filename: "{app}\{#MyAppExeName}"; WorkingDir: "{app}"
Name: "{group}\{cm:UninstallProgram,{#MyAppName}}"; Filename: "{uninstallexe}"

[Registry]
; 右键菜单：安装时直接写入当前用户，卸载时整体删除。
; 应用内「设置 → 资源管理器右键菜单」也可以随时重新安装 / 卸载（便携版用户走这条路）。
Root: HKCU; Subkey: "Software\Classes\*\shell\CloudLens.Upload"; ValueType: string; ValueName: ""; ValueData: "上传到 CloudLens 云盘"; Flags: uninsdeletekey
Root: HKCU; Subkey: "Software\Classes\*\shell\CloudLens.Upload"; ValueType: string; ValueName: "Icon"; ValueData: "{app}\{#MyAppExeName},0"
Root: HKCU; Subkey: "Software\Classes\*\shell\CloudLens.Upload"; ValueType: string; ValueName: "MultiSelectModel"; ValueData: "Document"
Root: HKCU; Subkey: "Software\Classes\*\shell\CloudLens.Upload"; ValueType: string; ValueName: "Position"; ValueData: "top"
Root: HKCU; Subkey: "Software\Classes\*\shell\CloudLens.Upload\command"; ValueType: string; ValueName: ""; ValueData: """{app}\cloudlens-engine.exe"" --shell-upload ""%1"""
Root: HKCU; Subkey: "Software\Classes\Directory\shell\CloudLens.Upload"; ValueType: string; ValueName: ""; ValueData: "上传到 CloudLens 云盘"; Flags: uninsdeletekey
Root: HKCU; Subkey: "Software\Classes\Directory\shell\CloudLens.Upload"; ValueType: string; ValueName: "Icon"; ValueData: "{app}\{#MyAppExeName},0"
Root: HKCU; Subkey: "Software\Classes\Directory\shell\CloudLens.Upload"; ValueType: string; ValueName: "MultiSelectModel"; ValueData: "Document"
Root: HKCU; Subkey: "Software\Classes\Directory\shell\CloudLens.Upload"; ValueType: string; ValueName: "Position"; ValueData: "top"
Root: HKCU; Subkey: "Software\Classes\Directory\shell\CloudLens.Upload\command"; ValueType: string; ValueName: ""; ValueData: """{app}\cloudlens-engine.exe"" --shell-upload ""%1"""
Root: HKCU; Subkey: "Software\Classes\Directory\Background\shell\CloudLens.Upload"; ValueType: string; ValueName: ""; ValueData: "上传此文件夹到 CloudLens 云盘"; Flags: uninsdeletekey
Root: HKCU; Subkey: "Software\Classes\Directory\Background\shell\CloudLens.Upload"; ValueType: string; ValueName: "Icon"; ValueData: "{app}\{#MyAppExeName},0"
Root: HKCU; Subkey: "Software\Classes\Directory\Background\shell\CloudLens.Upload"; ValueType: string; ValueName: "MultiSelectModel"; ValueData: "Single"
Root: HKCU; Subkey: "Software\Classes\Directory\Background\shell\CloudLens.Upload\command"; ValueType: string; ValueName: ""; ValueData: """{app}\cloudlens-engine.exe"" --shell-upload ""%V"""
Root: HKCU; Subkey: "Software\Classes\Drive\shell\CloudLens.Upload"; ValueType: string; ValueName: ""; ValueData: "上传到 CloudLens 云盘"; Flags: uninsdeletekey
Root: HKCU; Subkey: "Software\Classes\Drive\shell\CloudLens.Upload"; ValueType: string; ValueName: "Icon"; ValueData: "{app}\{#MyAppExeName},0"
Root: HKCU; Subkey: "Software\Classes\Drive\shell\CloudLens.Upload"; ValueType: string; ValueName: "MultiSelectModel"; ValueData: "Document"
Root: HKCU; Subkey: "Software\Classes\Drive\shell\CloudLens.Upload\command"; ValueType: string; ValueName: ""; ValueData: """{app}\cloudlens-engine.exe"" --shell-upload ""%1"""
Root: HKCU; Subkey: "Software\Classes\SystemFileAssociations\.docx\shell\CloudLens.Open"; ValueType: string; ValueName: ""; ValueData: "用 CloudLens 打开并编辑"; Flags: uninsdeletekey
Root: HKCU; Subkey: "Software\Classes\SystemFileAssociations\.docx\shell\CloudLens.Open"; ValueType: string; ValueName: "Icon"; ValueData: "{app}\{#MyAppExeName},0"
Root: HKCU; Subkey: "Software\Classes\SystemFileAssociations\.docx\shell\CloudLens.Open\command"; ValueType: string; ValueName: ""; ValueData: """{app}\cloudlens-engine.exe"" --shell-open ""%1"""
Root: HKCU; Subkey: "Software\Classes\SystemFileAssociations\.docm\shell\CloudLens.Open"; ValueType: string; ValueName: ""; ValueData: "用 CloudLens 打开并编辑"; Flags: uninsdeletekey
Root: HKCU; Subkey: "Software\Classes\SystemFileAssociations\.docm\shell\CloudLens.Open"; ValueType: string; ValueName: "Icon"; ValueData: "{app}\{#MyAppExeName},0"
Root: HKCU; Subkey: "Software\Classes\SystemFileAssociations\.docm\shell\CloudLens.Open\command"; ValueType: string; ValueName: ""; ValueData: """{app}\cloudlens-engine.exe"" --shell-open ""%1"""
Root: HKCU; Subkey: "Software\Classes\SystemFileAssociations\.xlsx\shell\CloudLens.Open"; ValueType: string; ValueName: ""; ValueData: "用 CloudLens 打开并编辑"; Flags: uninsdeletekey
Root: HKCU; Subkey: "Software\Classes\SystemFileAssociations\.xlsx\shell\CloudLens.Open"; ValueType: string; ValueName: "Icon"; ValueData: "{app}\{#MyAppExeName},0"
Root: HKCU; Subkey: "Software\Classes\SystemFileAssociations\.xlsx\shell\CloudLens.Open\command"; ValueType: string; ValueName: ""; ValueData: """{app}\cloudlens-engine.exe"" --shell-open ""%1"""
Root: HKCU; Subkey: "Software\Classes\SystemFileAssociations\.xlsm\shell\CloudLens.Open"; ValueType: string; ValueName: ""; ValueData: "用 CloudLens 打开并编辑"; Flags: uninsdeletekey
Root: HKCU; Subkey: "Software\Classes\SystemFileAssociations\.xlsm\shell\CloudLens.Open"; ValueType: string; ValueName: "Icon"; ValueData: "{app}\{#MyAppExeName},0"
Root: HKCU; Subkey: "Software\Classes\SystemFileAssociations\.xlsm\shell\CloudLens.Open\command"; ValueType: string; ValueName: ""; ValueData: """{app}\cloudlens-engine.exe"" --shell-open ""%1"""
Root: HKCU; Subkey: "Software\Classes\SystemFileAssociations\.pptx\shell\CloudLens.Open"; ValueType: string; ValueName: ""; ValueData: "用 CloudLens 打开并编辑"; Flags: uninsdeletekey
Root: HKCU; Subkey: "Software\Classes\SystemFileAssociations\.pptx\shell\CloudLens.Open"; ValueType: string; ValueName: "Icon"; ValueData: "{app}\{#MyAppExeName},0"
Root: HKCU; Subkey: "Software\Classes\SystemFileAssociations\.pptx\shell\CloudLens.Open\command"; ValueType: string; ValueName: ""; ValueData: """{app}\cloudlens-engine.exe"" --shell-open ""%1"""
Root: HKCU; Subkey: "Software\Classes\SystemFileAssociations\.pptm\shell\CloudLens.Open"; ValueType: string; ValueName: ""; ValueData: "用 CloudLens 打开并编辑"; Flags: uninsdeletekey
Root: HKCU; Subkey: "Software\Classes\SystemFileAssociations\.pptm\shell\CloudLens.Open"; ValueType: string; ValueName: "Icon"; ValueData: "{app}\{#MyAppExeName},0"
Root: HKCU; Subkey: "Software\Classes\SystemFileAssociations\.pptm\shell\CloudLens.Open\command"; ValueType: string; ValueName: ""; ValueData: """{app}\cloudlens-engine.exe"" --shell-open ""%1"""

[Run]
Filename: "{app}\{#MyAppExeName}"; Description: "{cm:LaunchProgram,{#StringChange(MyAppName, '&', '&&')}}"; Flags: nowait postinstall skipifsilent

[Code]
var
  WinFspInstallFailed: Boolean;

function WinFspInstalled: Boolean;
begin
  { WinFsp 的驱动与用户态 DLL 由官方 MSI 安装到 Program Files (x86)\WinFsp }
  Result := FileExists(ExpandConstant('{commonpf32}\WinFsp\bin\winfsp-x64.dll'));
end;

function PrepareToInstall(var NeedsRestart: Boolean): String;
var
  MsiPath: String;
  ResultCode: Integer;
begin
  Result := '';
  if not WinFspInstalled then
  begin
    ExtractTemporaryFile('{#WinFspMsi}');
    MsiPath := ExpandConstant('{tmp}\{#WinFspMsi}');
    WizardForm.StatusLabel.Caption := '正在安装 WinFsp 2.1 虚拟盘驱动…';
    if (not Exec('msiexec.exe', '/i "' + MsiPath + '" /qn /norestart', '',
                 SW_HIDE, ewWaitUntilTerminated, ResultCode))
       or ((ResultCode <> 0) and (ResultCode <> 3010)) then
    begin
      WinFspInstallFailed := True;
    end;
  end;
end;

procedure CurStepChanged(CurStep: TSetupStep);
begin
  if (CurStep = ssPostInstall) and WinFspInstallFailed then
    MsgBox('WinFsp 虚拟盘驱动没有安装成功，CloudLens 仍可使用仪表盘、文件管理和传输功能，'
           + '但“挂载”功能不可用。' + #13#10#13#10
           + '可以到 https://winfsp.dev/rel/ 下载 2.1 版手动安装，或安装本安装包目录里的 WinFsp MSI，'
           + '装好后重新打开 CloudLens 即可。', mbInformation, MB_OK);
end;
