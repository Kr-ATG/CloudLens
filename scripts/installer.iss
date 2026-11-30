; CloudLens 云镜 —— Inno Setup 6 安装包脚本
;
; 由 scripts\build.ps1 调用，不要直接双击编译：
;   ISCC.exe /DMyAppVersion=1.0.0 /DWinFspMsi=WinFsp-2.1.25156.msi installer.iss
;
; 依赖目录结构（由 build.ps1 生成）：
;   ..\dist\CloudLens\            应用文件（cloudlens.exe / 引擎 / dll / data）
;   ..\dist\CloudLens\installers\ WinFsp 官方 MSI
;   ..\LICENSE  ..\app\windows\runner\resources\app_icon.ico

#ifndef MyAppVersion
  #define MyAppVersion "1.0.0"
#endif
#ifndef WinFspMsi
  #define WinFspMsi "WinFsp-2.1.25156.msi"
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
DisableWelcomePage=no
LicenseFile=..\LICENSE
OutputDir=..\dist
OutputBaseFilename=CloudLens-Setup-{#MyAppVersion}
SetupIconFile=..\app\windows\runner\resources\app_icon.ico
UninstallDisplayIcon={app}\{#MyAppExeName}
Compression=lzma2/max
SolidCompression=yes
WizardStyle=modern
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
MinVersion=10.0
PrivilegesRequired=admin
CloseApplications=yes
RestartApplications=no
AllowNoIcons=yes
VersionInfoVersion={#MyAppVersion}
VersionInfoCompany={#MyAppPublisher}
VersionInfoDescription={#MyAppName} 安装程序
VersionInfoProductName={#MyAppShortName}
VersionInfoCopyright=MIT License

[Languages]
Name: "chinesesimplified"; MessagesFile: "lang\ChineseSimplified.isl"
Name: "english"; MessagesFile: "compiler:Default.isl"

[Tasks]
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"; GroupDescription: "{cm:AdditionalIcons}"; Flags: unchecked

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
Name: "{autodesktop}\{#MyAppName}"; Filename: "{app}\{#MyAppExeName}"; WorkingDir: "{app}"; Tasks: desktopicon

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

procedure InitializeWizard;
begin
  WizardForm.WelcomeLabel2.Caption :=
    '即将把 CloudLens 云镜安装到你的电脑。' + #13#10#13#10
    + 'CloudLens 会读取 Google Drive 的真实配额，并把云盘挂载成 Windows 本地磁盘（默认 X:），'
    + '资源管理器里就能看到真实的 5 TB 容量。' + #13#10#13#10
    + '安装程序会检测系统是否已安装 WinFsp 虚拟盘驱动；如果缺失，会自动为你装好（仅在缺失时执行）。';
end;
