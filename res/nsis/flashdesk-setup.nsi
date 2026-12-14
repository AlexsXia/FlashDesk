; Single-file Windows setup executable. The MSI is embedded and handed to
; Windows Installer, so install, upgrade, service setup and uninstall keep the
; behavior of the MSI instead of duplicating it in a second installer.
;
; Interactive runs show the MSI's own UI. Silent runs (/S, or the in-app
; updater's legacy --flashdesk-update) install with LAUNCH_TRAY_APP=N so the
; caller can reopen the installed app once the setup exits.

Unicode true
!include "FileFunc.nsh"

!ifndef VERSION
  !define VERSION "0.0.0"
!endif
!ifndef MSI_FILE
  !error "MSI_FILE must name the built MSI"
!endif
!ifndef OUTFILE
  !define OUTFILE "flashdesk-setup.exe"
!endif

Name "FlashDesk ${VERSION}"
; Left empty on purpose: the in-app updater passes /D=<service install dir>,
; which becomes $INSTDIR. Interactive runs use the MSI's own directory page.
InstallDir ""
OutFile "${OUTFILE}"
RequestExecutionLevel admin
SetCompressor /SOLID lzma

!ifdef ICON_FILE
  Icon "${ICON_FILE}"
!endif

VIProductVersion "${VERSION}.0"
VIAddVersionKey "ProductName" "FlashDesk"
VIAddVersionKey "FileDescription" "FlashDesk setup"
VIAddVersionKey "FileVersion" "${VERSION}"
VIAddVersionKey "ProductVersion" "${VERSION}"

Function .onInit
  ${GetParameters} $R0
  StrCmp $R0 "--flashdesk-update" 0 init_done
    ; Updaters from builds that used the portable packer pass this switch.
    SetSilent silent
  init_done:
FunctionEnd

Section "Install"
  InitPluginsDir
  SetOutPath "$PLUGINSDIR"
  File /oname=FlashDesk.msi "${MSI_FILE}"

  IfSilent silent

  ExecWait '"$SYSDIR\msiexec.exe" /i "$PLUGINSDIR\FlashDesk.msi"' $0
  Goto finished

silent:
  StrCmp $INSTDIR "" silent_default
  ExecWait '"$SYSDIR\msiexec.exe" /i "$PLUGINSDIR\FlashDesk.msi" /qn LAUNCH_TRAY_APP=N REBOOT=ReallySuppress /norestart INSTALLFOLDER_INNER="$INSTDIR"' $0
  Goto silent_result
silent_default:
  ExecWait '"$SYSDIR\msiexec.exe" /i "$PLUGINSDIR\FlashDesk.msi" /qn LAUNCH_TRAY_APP=N REBOOT=ReallySuppress /norestart' $0
silent_result:
  StrCmp $0 "0" silent_ok
  StrCmp $0 "1641" silent_ok
  StrCmp $0 "3010" silent_ok
  SetErrorLevel 1
  Goto finished

silent_ok:
  SetErrorLevel 0

finished:
SectionEnd
