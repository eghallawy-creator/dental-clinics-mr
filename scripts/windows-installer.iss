; Dental Clinics MR — unsigned Windows installer.
; This installs the Flutter desktop client only. The API/database run as a
; separate local Docker Compose stack or on an approved HTTPS server.
; Do not use this unsigned build for real patient information.

#define MyAppName "Dental Clinics MR"
#define MyAppVersion "0.1.0"
#define MyAppPublisher "Dental Clinics MR"
#define MyAppExeName "DentalClinicsMR.exe"

[Setup]
AppId={{D7E3A61C-1E91-4A22-90E4-1C2F6DCC8A51}
AppName={#MyAppName}
AppVersion={#MyAppVersion}
AppPublisher={#MyAppPublisher}
AppComments=Native Flutter desktop client. Requires a reachable Dental Clinics MR API server.
DefaultDirName={autopf}\Dental Clinics MR
DefaultGroupName={#MyAppName}
DisableProgramGroupPage=yes
UninstallDisplayIcon={app}\{#MyAppExeName}
UninstallDisplayName={#MyAppName}
OutputDir=..\apps\clinic_app\build\windows\installer
OutputBaseFilename=DentalClinicsMR-Setup-x64-UNSIGNED
SetupLogging=yes
Compression=lzma2/ultra64
SolidCompression=yes
WizardStyle=modern
PrivilegesRequired=admin
ArchitecturesAllowed=x64
ArchitecturesInstallIn64BitMode=x64
MinVersion=10.0.17763
VersionInfoCompany={#MyAppPublisher}
VersionInfoDescription={#MyAppName} Windows installer (unsigned QA build)
VersionInfoProductName={#MyAppName}
VersionInfoProductVersion={#MyAppVersion}

[Tasks]
Name: "desktopicon"; Description: "Create a desktop shortcut"; GroupDescription: "Additional icons:"; Flags: unchecked

[Files]
Source: "..\apps\clinic_app\build\windows\x64\runner\Release\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs

[Icons]
Name: "{autoprograms}\{#MyAppName}"; Filename: "{app}\{#MyAppExeName}"
Name: "{autodesktop}\{#MyAppName}"; Filename: "{app}\{#MyAppExeName}"; Tasks: desktopicon

[Run]
Filename: "{app}\{#MyAppExeName}"; Description: "Launch {#MyAppName}"; Flags: postinstall nowait skipifsilent
