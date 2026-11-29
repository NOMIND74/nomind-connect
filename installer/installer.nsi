Unicode true

!include "MUI2.nsh"
!include "FileFunc.nsh"
!include "LogicLib.nsh"
!include "x64.nsh"

!define APPNAME      "NOMIND Connect"
!ifndef APPVERSION
  !define APPVERSION "1.0"
!endif
!ifndef APPVERSION4
  !define APPVERSION4 "1.0.0.0"
!endif
!define COMPANY      "NOMIND"
!define EXENAME      "NOMIND Connect.exe"
!define UNKEY        "Software\Microsoft\Windows\CurrentVersion\Uninstall\NOMIND Connect"
!define RUNKEY       "Software\Microsoft\Windows\CurrentVersion\Run"
!define GUARDNAME    "NOMIND Connect Guard"

Name "${APPNAME}"
OutFile "..\NOMIND-Connect-Setup.exe"
InstallDir "$PROGRAMFILES64\${APPNAME}"
InstallDirRegKey HKLM "Software\NOMIND Connect" "InstallDir"
RequestExecutionLevel admin
SetCompressor /SOLID lzma
ShowInstDetails show
ShowUninstDetails show

VIProductVersion "${APPVERSION4}"
VIAddVersionKey "ProductName" "${APPNAME}"
VIAddVersionKey "FileDescription" "Установщик NOMIND Connect"
VIAddVersionKey "FileVersion" "${APPVERSION4}"
VIAddVersionKey "ProductVersion" "${APPVERSION}"
VIAddVersionKey "CompanyName" "${COMPANY}"
VIAddVersionKey "LegalCopyright" "${COMPANY}"

!define MUI_ICON   "..\nomind.ico"
!define MUI_UNICON "..\nomind.ico"
!define MUI_ABORTWARNING
; Автозапуск после установки убран: установщик работает от администратора,
; и запущенное из него приложение писало бы данные в Program Files.
!define MUI_DIRECTORYPAGE_TEXT_TOP "Программа будет установлена в выбранную папку. Можно указать любой диск — папка создастся сама."

!insertmacro MUI_PAGE_WELCOME
!insertmacro MUI_PAGE_DIRECTORY
!insertmacro MUI_PAGE_INSTFILES
!insertmacro MUI_PAGE_FINISH

!insertmacro MUI_UNPAGE_CONFIRM
!insertmacro MUI_UNPAGE_INSTFILES

!insertmacro MUI_LANGUAGE "Russian"

Function .onInit
  ${If} ${RunningX64}
    SetRegView 64
  ${EndIf}
FunctionEnd

; Защита от установки в корень диска: иначе удаление сделает RMDir /r "D:\".
Function .onVerifyInstDir
  StrLen $0 "$INSTDIR"
  ${If} $0 < 4
    Abort
  ${EndIf}
FunctionEnd

Function un.onInit
  ${If} ${RunningX64}
    SetRegView 64
  ${EndIf}
FunctionEnd

Section "NOMIND Connect" SecMain
  SetShellVarContext current
  SetOutPath "$INSTDIR"

  ; Если поверх уже установленной версии — сначала аккуратно закрываем её.
  ; Стоп-скрипты распаковываем из payload установщика во временную папку
  ; $PLUGINSDIR: каталог установки может быть доступен на запись обычным
  ; пользователям, и запускать от администратора файлы из него нельзя.
  IfFileExists "$INSTDIR\NOMINDStop.ps1" 0 noOld
    InitPluginsDir
    CreateDirectory "$PLUGINSDIR\nomind-stop"
    SetOutPath "$PLUGINSDIR\nomind-stop"
    File "/oname=NOMINDStop.ps1" "stage\NOMINDStop.ps1"
    File "/oname=engine.ps1" "stage\engine.ps1"
    nsExec::ExecToLog 'powershell.exe -NoProfile -ExecutionPolicy Bypass -File "$PLUGINSDIR\nomind-stop\NOMINDStop.ps1" -AppDir "$INSTDIR"'
    Pop $0
    SetOutPath "$INSTDIR"
  noOld:

  ; Всё содержимое папки (staging готовится сборщиком, без runtime и без данных).
  File /r "stage\*.*"

  ; Эти файлы кладём только на чистую установку: при обновлении поверх
  ; установленной версии серверы, настройки и список сайтов не затираются.
  SetOverwrite off
  ${IfNot} ${FileExists} "$INSTDIR\servers.json"
    File "defaults\servers.json"
  ${EndIf}
  ${IfNot} ${FileExists} "$INSTDIR\settings.json"
    File "defaults\settings.json"
  ${EndIf}
  ${IfNot} ${FileExists} "$INSTDIR\domains.txt"
    File "defaults\domains.txt"
  ${EndIf}
  SetOverwrite on

  CreateDirectory "$INSTDIR\runtime"

  CreateShortCut "$DESKTOP\${APPNAME}.lnk" "$INSTDIR\${EXENAME}" "" "$INSTDIR\${EXENAME}" 0
  CreateDirectory "$SMPROGRAMS\${APPNAME}"
  CreateShortCut "$SMPROGRAMS\${APPNAME}\${APPNAME}.lnk" "$INSTDIR\${EXENAME}" "" "$INSTDIR\${EXENAME}" 0
  CreateShortCut "$SMPROGRAMS\${APPNAME}\Удалить ${APPNAME}.lnk" "$INSTDIR\uninstall.exe"

  WriteRegStr HKLM "Software\NOMIND Connect" "InstallDir" "$INSTDIR"

  WriteRegStr HKLM "${UNKEY}" "DisplayName"     "${APPNAME}"
  WriteRegStr HKLM "${UNKEY}" "DisplayVersion"  "${APPVERSION}"
  WriteRegStr HKLM "${UNKEY}" "Publisher"       "${COMPANY}"
  WriteRegStr HKLM "${UNKEY}" "DisplayIcon"     "$INSTDIR\${EXENAME}"
  WriteRegStr HKLM "${UNKEY}" "InstallLocation" "$INSTDIR"
  WriteRegStr HKLM "${UNKEY}" "UninstallString" '"$INSTDIR\uninstall.exe"'
  WriteRegStr HKLM "${UNKEY}" "QuietUninstallString" '"$INSTDIR\uninstall.exe" /S'
  WriteRegDWORD HKLM "${UNKEY}" "NoModify" 1
  WriteRegDWORD HKLM "${UNKEY}" "NoRepair" 1
  ${GetSize} "$INSTDIR" "/S=0K" $0 $1 $2
  WriteRegDWORD HKLM "${UNKEY}" "EstimatedSize" "$0"

  ; Автозапуск сторожа при входе в Windows (тот же ключ, что пишет сама программа).
  WriteRegStr HKCU "${RUNKEY}" "${GUARDNAME}" 'wscript.exe "$INSTDIR\NOMINDGuard.vbs"'

  WriteUninstaller "$INSTDIR\uninstall.exe"
SectionEnd

Section "Uninstall"
  SetShellVarContext current

  ; Снять прокси и погасить xray, иначе после удаления не будет интернета.
  ; Тот же приём: payload установщика -> $PLUGINSDIR, а не файлы из $INSTDIR.
  IfFileExists "$INSTDIR\NOMINDStop.ps1" 0 noStop
    InitPluginsDir
    CreateDirectory "$PLUGINSDIR\nomind-stop"
    SetOutPath "$PLUGINSDIR\nomind-stop"
    File "/oname=NOMINDStop.ps1" "stage\NOMINDStop.ps1"
    File "/oname=engine.ps1" "stage\engine.ps1"
    nsExec::ExecToLog 'powershell.exe -NoProfile -ExecutionPolicy Bypass -File "$PLUGINSDIR\nomind-stop\NOMINDStop.ps1" -AppDir "$INSTDIR"'
    Pop $0
    SetOutPath "$INSTDIR"
  noStop:

  Delete "$DESKTOP\${APPNAME}.lnk"
  Delete "$SMPROGRAMS\${APPNAME}\${APPNAME}.lnk"
  Delete "$SMPROGRAMS\${APPNAME}\Удалить ${APPNAME}.lnk"
  RMDir  "$SMPROGRAMS\${APPNAME}"

  DeleteRegValue HKCU "${RUNKEY}" "${GUARDNAME}"
  DeleteRegKey HKLM "${UNKEY}"
  DeleteRegKey HKLM "Software\NOMIND Connect"

  MessageBox MB_YESNO|MB_ICONQUESTION "Удалить также настройки, список серверов и логи (папка %APPDATA%\NOMIND Connect)?" /SD IDNO IDNO skipData
    RMDir /r "$APPDATA\NOMIND Connect"
  skipData:

  RMDir /r "$INSTDIR"
SectionEnd
