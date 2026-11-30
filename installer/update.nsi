Unicode true

!include "FileFunc.nsh"
!include "LogicLib.nsh"
!include "x64.nsh"

!define APPNAME "NOMIND Connect"
!ifndef APPVERSION
  !define APPVERSION "1.0"
!endif
!ifndef APPVERSION4
  !define APPVERSION4 "1.0.0.0"
!endif

; ===========================================================================
;  NOMIND Connect — пакет обновления «на месте».
;
;  Чем отличается от полного установщика (installer.nsi):
;    * ни одной страницы мастера — обновление идёт молча;
;    * RequestExecutionLevel user: UAC не нужен, если папка программы
;      доступна на запись (обычная установка на D:\Apps и подобных);
;    * никаких ярлыков, ключа автозапуска и записей uninstall-ключа;
;    * servers.json, settings.json, domains.txt и runtime в пакет не входят,
;      поэтому данные пользователя перезаписать нечем;
;    * stale-файлы программы не удаляются, только перезаписываются.
;
;  Запуск:  NOMIND-Connect-Update.exe /S /D=<папка установки>
;  Коды возврата:
;    0 — файлы обновлены;
;    2 — в папке нет установленного NOMIND Connect (защита от /D= с опечаткой);
;    1 — ошибка копирования.
; ===========================================================================

Name "${APPNAME} Update"
OutFile "..\NOMIND-Connect-Update.exe"
InstallDir "$PROGRAMFILES64\${APPNAME}"
InstallDirRegKey HKLM "Software\NOMIND Connect" "InstallDir"
RequestExecutionLevel user
SetCompressor /SOLID lzma
SilentInstall silent
ShowInstDetails nevershow
BrandingText "${APPNAME} ${APPVERSION}"

VIProductVersion "${APPVERSION4}"
VIAddVersionKey "ProductName" "${APPNAME}"
VIAddVersionKey "FileDescription" "Пакет обновления NOMIND Connect"
VIAddVersionKey "FileVersion" "${APPVERSION4}"
VIAddVersionKey "ProductVersion" "${APPVERSION}"
VIAddVersionKey "CompanyName" "NOMIND"
VIAddVersionKey "LegalCopyright" "NOMIND"

Function .onInit
  ${If} ${RunningX64}
    SetRegView 64
  ${EndIf}
FunctionEnd

Section "Update"
  SetShellVarContext current

  ; Папка должна выглядеть как установка NOMIND Connect. Иначе молча
  ; копировать файлы в произвольный каталог нельзя.
  IfFileExists "$INSTDIR\NOMINDConnect.ps1" 0 notInstalled

  SetOutPath "$INSTDIR"
  SetOverwrite on
  File /r "stage\*.*"

  ; Файлы данных и runtime намеренно отсутствуют в payload: установщик
  ; обновления не должен трогать servers.json, settings.json, domains.txt.
  CreateDirectory "$INSTDIR\runtime"

  SetErrorLevel 0
  Goto finished

  notInstalled:
    SetErrorLevel 2

  finished:
SectionEnd
