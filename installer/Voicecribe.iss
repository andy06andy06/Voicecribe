; Voicecribe 的 Windows 安裝程式（Inno Setup 6）。
; 安裝到目前使用者的資料夾（%LOCALAPPDATA%\Programs\Voicecribe），不需要系統管理員權限。
; 會出現在 Windows 設定 › 應用程式，可以從那裡解除安裝。
;
; 編譯（在 repo 根目錄，先執行 scripts\publish.ps1 產生程式資料夾 dist\app）：
;   iscc /DAppVersion=1.1.3 installer\Voicecribe.iss
; 這個檔案要存成 UTF-8 with BOM，中文字才不會亂碼。

#ifndef AppVersion
  #define AppVersion "0.0.0"
#endif
#ifndef SourceDir
  #define SourceDir "..\dist\app"
#endif
#ifndef OutputDir
  #define OutputDir "..\dist"
#endif

[Setup]
; AppId 固定不變：升級時才會覆蓋同一個安裝，而不是裝成第二份
AppId={{DABEBAD1-5207-4BA0-948C-73BF83941F9D}
AppName=Voicecribe
AppVersion={#AppVersion}
AppVerName=Voicecribe {#AppVersion}
AppPublisher=Voicecribe
AppPublisherURL=https://github.com/andy06andy06/Voicecribe
AppSupportURL=https://github.com/andy06andy06/Voicecribe/issues
AppCopyright=© 2026 Voicecribe
; 安裝程式本身的檔案內容（發行者、描述、版權），防毒軟體和 SmartScreen 會參考
VersionInfoVersion={#AppVersion}
VersionInfoCompany=Voicecribe
VersionInfoDescription=Voicecribe 安裝程式
VersionInfoProductName=Voicecribe
VersionInfoProductVersion={#AppVersion}
VersionInfoCopyright=© 2026 Voicecribe
DefaultDirName={localappdata}\Programs\Voicecribe
DisableDirPage=yes
DisableProgramGroupPage=yes
DisableReadyPage=yes
PrivilegesRequired=lowest
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
MinVersion=10.0.17763
SetupIconFile=..\src\Voicecribe.App\Assets\Voicecribe.ico
UninstallDisplayIcon={app}\Voicecribe.exe
UninstallDisplayName=Voicecribe
OutputDir={#OutputDir}
OutputBaseFilename=Voicecribe-{#AppVersion}-Setup
Compression=lzma2/max
SolidCompression=yes
WizardStyle=modern
CloseApplications=no

[Languages]
; 繁體中文翻譯取自 Inno Setup 官方原始碼（jrsoftware/issrc 的 Files/Languages/ChineseTraditional.isl），
; Inno Setup 6.7 安裝時沒有附這個檔案，所以放在 repo 裡
Name: "zh_tw"; MessagesFile: "Languages\ChineseTraditional.isl"

[CustomMessages]
DesktopIcon=建立桌面捷徑
LaunchApp=啟動 Voicecribe

[Tasks]
Name: "desktopicon"; Description: "{cm:DesktopIcon}"

[InstallDelete]
; 程式資料夾整個換成新版：先刪掉舊版的程式檔，舊版有、新版沒有的檔案才不會留著
Type: files; Name: "{app}\*.dll"
Type: files; Name: "{app}\*.json"
Type: files; Name: "{app}\*.pdb"
Type: filesandordirs; Name: "{app}\zh-Hant"
Type: filesandordirs; Name: "{app}\en"

[Files]
Source: "{#SourceDir}\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs

[Icons]
; 「開始」功能表（可以從開始搜尋 Voicecribe），桌面捷徑可選
Name: "{userprograms}\Voicecribe"; Filename: "{app}\Voicecribe.exe"
Name: "{userdesktop}\Voicecribe"; Filename: "{app}\Voicecribe.exe"; Tasks: desktopicon

[Run]
Filename: "{app}\Voicecribe.exe"; Description: "{cm:LaunchApp}"; Flags: nowait postinstall skipifsilent
; App 內的自動更新以 /VERYSILENT /RELAUNCH=1 執行，裝完在背景重新開啟並顯示「已更新」通知
Filename: "{app}\Voicecribe.exe"; Parameters: "--background --updated"; Flags: nowait; Check: ShouldRelaunch

[Code]
// 安裝或升級前、解除安裝前，先關掉正在執行的 Voicecribe（它常駐在系統匣，檔案會被鎖住）
procedure StopRunningApp();
var
  ResultCode: Integer;
begin
  Exec(ExpandConstant('{sys}\taskkill.exe'), '/f /im Voicecribe.exe', '', SW_HIDE, ewWaitUntilTerminated, ResultCode);
  Sleep(500);
end;

function ShouldRelaunch(): Boolean;
begin
  Result := ExpandConstant('{param:RELAUNCH|0}') = '1';
end;

function PrepareToInstall(var NeedsRestart: Boolean): String;
begin
  StopRunningApp();
  Result := '';
end;

function InitializeUninstall(): Boolean;
begin
  StopRunningApp();
  Result := True;
end;

// 解除安裝時拿掉「登入時自動啟動」的登錄值；使用者資料（%APPDATA%\Voicecribe）保留
procedure CurUninstallStepChanged(CurUninstallStep: TUninstallStep);
begin
  if CurUninstallStep = usPostUninstall then
  begin
    RegDeleteValue(HKEY_CURRENT_USER, 'Software\Microsoft\Windows\CurrentVersion\Run', 'Voicecribe');
    // App 為了顯示 Windows 通知登記的名稱與圖示
    RegDeleteKeyIncludingSubkeys(HKEY_CURRENT_USER, 'Software\Classes\AppUserModelId\Voicecribe.App');
  end;
end;
