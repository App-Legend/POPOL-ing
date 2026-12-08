; Windows 설치 파일 설정(Inno Setup). .github/workflows/release.yml 이 AppVersion 을 넘겨 부른다.
[Setup]
; AppId 를 바꾸면 업데이트가 아니라 두 번째 앱으로 설치된다.
AppId={{8F4B2C71-3D9A-4E6B-9C52-7A1E0D5F6B38}
AppName=popoling
AppVersion={#AppVersion}
AppPublisher=dev.popoling
DefaultDirName={autopf}\popoling
DisableProgramGroupPage=yes
; 관리자 권한 없이 내 계정에만 설치한다.
PrivilegesRequired=lowest
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
SetupIconFile=runner\resources\app_icon.ico
UninstallDisplayIcon={app}\popoling.exe
Compression=lzma2
SolidCompression=yes

[Languages]
Name: "en"; MessagesFile: "compiler:Default.isl"
#if FileExists(CompilerPath + "Languages\Korean.isl")
Name: "ko"; MessagesFile: "compiler:Languages\Korean.isl"
#endif

[Tasks]
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"

[Files]
Source: "..\build\windows\x64\runner\Release\*"; DestDir: "{app}"; Flags: recursesubdirs ignoreversion

[Icons]
Name: "{autoprograms}\popoling"; Filename: "{app}\popoling.exe"
Name: "{autodesktop}\popoling"; Filename: "{app}\popoling.exe"; Tasks: desktopicon

[Run]
Filename: "{app}\popoling.exe"; Description: "{cm:LaunchProgram,popoling}"; Flags: nowait postinstall skipifsilent
