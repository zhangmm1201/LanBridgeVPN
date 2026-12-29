Unicode true
!include "MUI2.nsh"
!include "LogicLib.nsh"
!include "FileFunc.nsh"
!include "x64.nsh"
!ifndef ARCH
  !error "ARCH must be x64 or arm64"
!endif
!if "${ARCH}" == "arm64"
  !define ARCH_LABEL "ARM64"
!else if "${ARCH}" == "x64"
  !define ARCH_LABEL "x64"
!else
  !error "ARCH must be x64 or arm64"
!endif
!define NAME "岚桥 VPN"
!define UNKEY "Software\Microsoft\Windows\CurrentVersion\Uninstall\LanBridgeVPN"
Name "${NAME} ${VERSION}"
InstallDir "$PROGRAMFILES64\LanBridgeVPN"
Var OldDir
Var OldVersion
Var CheckedDir
OutFile "${OUTPUT}"
RequestExecutionLevel admin
SetCompressor /SOLID lzma
SetCompressorDictSize 32
ShowInstDetails show
ShowUninstDetails show
VIProductVersion "${VERSION}.${BUILD}"
VIAddVersionKey "ProductName" "${NAME}"
VIAddVersionKey "ProductVersion" "${VERSION}"
VIAddVersionKey "FileVersion" "${VERSION}.${BUILD}"
VIAddVersionKey "FileDescription" "岚桥 VPN 安装程序 · Windows ${ARCH_LABEL}"
VIAddVersionKey "LegalCopyright" "LanBridge VPN · See bundled licenses"
!define MUI_ICON "app/LanBridge.ico"
!define MUI_UNICON "app/LanBridge.ico"
!define MUI_WELCOMEPAGE_TITLE "安装岚桥 VPN"
!define MUI_WELCOMEPAGE_TEXT "适用于 Windows 11 ${ARCH_LABEL}。安装程序将部署客户端、网络服务和虚拟网卡组件。$\r$\n$\r$\n更新前请断开 VPN，并从系统托盘退出岚桥 VPN。已有配置会保留。"
!insertmacro MUI_PAGE_WELCOME
!define MUI_DIRECTORYPAGE_TEXT_TOP "升级时默认使用原目录。更改位置时，请选择本机磁盘上的新文件夹，无需提前创建。"
!define MUI_PAGE_CUSTOMFUNCTION_LEAVE CheckDirectory
!insertmacro MUI_PAGE_DIRECTORY
!insertmacro MUI_PAGE_INSTFILES
!define MUI_FINISHPAGE_TEXT "安装完成。今后可从桌面或开始菜单打开「岚桥 VPN」。首次使用时，请导入或新增配置。"
!define MUI_FINISHPAGE_RUN "$INSTDIR\app\LanBridgeVPN.exe"
!define MUI_FINISHPAGE_RUN_TEXT "立即打开岚桥 VPN"
!define MUI_FINISHPAGE_RUN_FUNCTION OpenClient
!insertmacro MUI_PAGE_FINISH
!insertmacro MUI_UNPAGE_CONFIRM
!insertmacro MUI_UNPAGE_INSTFILES
!insertmacro MUI_LANGUAGE "SimpChinese"

; Keep the directory passed to the helper, written to the registry and used
; for upgrades identical. A final backslash also escapes a closing quote.
!macro TrimDirectory Folder
  ${Do}
    StrLen $0 ${Folder}
    ${IfThen} $0 <= 3 ${|} ${ExitDo} ${|}
    StrCpy $0 ${Folder} 1 -1
    ${IfThen} $0 != "\" ${|} ${ExitDo} ${|}
    StrCpy ${Folder} ${Folder} -1
  ${Loop}
!macroend

!macro Prepare
  SetRegView 64
  SetShellVarContext all
  ReadRegStr $OldDir HKLM "${UNKEY}" "InstallLocation"
  !insertmacro TrimDirectory $OldDir
  ReadRegStr $OldVersion HKLM "${UNKEY}" "DisplayVersion"
  ; A client-initiated update starts setup before exiting so that declining
  ; UAC leaves the existing client usable. Wait for its mutex to disappear.
  StrCpy $1 0
  ${GetParameters} $2
  ${If} $2 == "/UPDATE"
    StrCpy $1 100
  ${EndIf}
  waitForClient:
  System::Call 'kernel32::OpenMutexW(i 0x100000,i 0,w "Local\LanBridgeVPN.Window")p.r0'
  ${If} $0 != 0
    System::Call 'kernel32::CloseHandle(p r0)'
    ${If} $1 > 0
      IntOp $1 $1 - 1
      Sleep 100
      Goto waitForClient
    ${EndIf}
    MessageBox MB_RETRYCANCEL|MB_ICONEXCLAMATION "岚桥 VPN 仍在运行。请先断开 VPN，关闭弹窗，再从系统托盘退出岚桥 VPN，随后点「重试」。" /SD IDCANCEL IDRETRY waitForClient
    SetErrorLevel 1
    Abort
  ${EndIf}
!macroend
Function .onInit
!if "${ARCH}" == "arm64"
  ${IfNot} ${IsNativeARM64}
    MessageBox MB_OK|MB_ICONSTOP "此安装包需要 Windows 11 ARM64。x64 电脑请下载 Windows-x64 安装包。" /SD IDOK
    SetErrorLevel 1
    Abort
  ${EndIf}
!else
  ${IfNot} ${IsNativeAMD64}
    MessageBox MB_OK|MB_ICONSTOP "此安装包需要 Windows 11 x64。ARM64 电脑请下载 Windows-ARM64 安装包。" /SD IDOK
    SetErrorLevel 1
    Abort
  ${EndIf}
!endif
  !insertmacro Prepare
  ${If} $OldDir != ""
  ${AndIf} $INSTDIR == "$PROGRAMFILES64\LanBridgeVPN"
    StrCpy $INSTDIR $OldDir
  ${EndIf}
  ReadRegStr $0 HKLM "SOFTWARE\Microsoft\Windows NT\CurrentVersion" "CurrentBuildNumber"
  ${If} $0 < 22000
    MessageBox MB_OK|MB_ICONSTOP "此版本需要 Windows 11 或更高版本。" /SD IDOK
    SetErrorLevel 1
    Abort
  ${EndIf}
  InitPluginsDir
  File /oname=$PLUGINSDIR\Prepare.exe "${PREPARE_EXE}"
FunctionEnd
Function un.onInit
  !insertmacro Prepare
  ${If} $OldDir == ""
  ${OrIf} $OldDir != $INSTDIR
    MessageBox MB_OK|MB_ICONSTOP "安装位置已更改，请从系统「已安装的应用」中卸载当前版本。" /SD IDOK
    SetErrorLevel 1
    Abort
  ${EndIf}
FunctionEnd

Function CheckDirectory
  ; The directory page can copy its edit box back to $INSTDIR after LEAVE.
  ; Keep the exact path passed to the helper separate from that UI state.
  StrCpy $CheckedDir ""
  StrCpy $2 $INSTDIR
  !insertmacro TrimDirectory $2
  nsExec::ExecToStack '"$PLUGINSDIR\Prepare.exe" prepare-install "$2" --nsis'
  Pop $0
  Pop $1
  ${If} $0 != "0"
    ${If} $0 == "error"
      StrCpy $1 "无法启动 Prepare.exe，请检查安装包是否完整或被系统拦截。"
    ${ElseIf} $0 != "1"
    ${OrIf} $1 == ""
      StrCpy $1 "目录检查失败（代码：$0），请重新运行安装包。"
    ${EndIf}
    DetailPrint "$1"
    MessageBox MB_OK|MB_ICONEXCLAMATION "$1" /SD IDOK
    IfSilent 0 +2
      SetErrorLevel 1
    Abort
  ${EndIf}
  StrCpy $CheckedDir $2
FunctionEnd

Function OpenClient
  ; Hand off to the interactive desktop instead of inheriting setup's admin token.
  SetOutPath "$INSTDIR\app"
  ClearErrors
  ExecShell "open" "$WINDIR\explorer.exe" '"$INSTDIR\app\LanBridgeVPN.exe"'
  IfErrors 0 +2
    MessageBox MB_OK|MB_ICONINFORMATION "请双击桌面的「岚桥 VPN」快捷方式打开客户端。"
FunctionEnd

!macro RegisterApplication Folder ReleaseVersion
  WriteRegStr HKLM "${UNKEY}" "InstallLocation" "${Folder}"
  WriteRegStr HKLM "${UNKEY}" "DisplayName" "${NAME}"
  WriteRegStr HKLM "${UNKEY}" "DisplayVersion" "${ReleaseVersion}"
  WriteRegStr HKLM "${UNKEY}" "Architecture" "${ARCH}"
  WriteRegStr HKLM "${UNKEY}" "DisplayIcon" "${Folder}\app\LanBridgeVPN.exe"
  WriteRegStr HKLM "${UNKEY}" "UninstallString" '"${Folder}\Uninstall.exe"'
  WriteRegDWORD HKLM "${UNKEY}" "NoModify" 1
  WriteRegDWORD HKLM "${UNKEY}" "NoRepair" 1
!macroend

Section "岚桥 VPN"
  ${If} ${Silent}
    Call CheckDirectory
  ${EndIf}
  ${If} $CheckedDir == ""
    SetErrorLevel 1
    Abort
  ${EndIf}
  StrCpy $INSTDIR $CheckedDir
  SetOutPath "$INSTDIR"
  IfFileExists "$INSTDIR\previous\LanBridgeService.exe" 0 stage
  IfFileExists "$INSTDIR\app\LanBridgeService.exe" stage
  ClearErrors
  Rename "$INSTDIR\previous" "$INSTDIR\app"
  IfErrors recoveryFailed
  stage:
  RMDir /r "$INSTDIR\candidate"
  ClearErrors
  SetOutPath "$INSTDIR\candidate"
  File /r "${PAYLOAD_FILES}"
  IfErrors failed
  SetOutPath "$INSTDIR"
  WriteUninstaller "$INSTDIR\candidate\Uninstall.exe"
  IfErrors failed
  RMDir /r "$INSTDIR\previous"
  IfFileExists "$INSTDIR\previous\*.*" failed
  ; Older service binaries read InstallLocation again before stop/uninstall
  ; and reject trailing separators. Only repair the verified, equivalent path.
  ${If} $OldDir != ""
    ReadRegStr $1 HKLM "${UNKEY}" "InstallLocation"
    ${If} $1 != $OldDir
      !insertmacro TrimDirectory $1
      StrCmp $1 $OldDir 0 failed
      ClearErrors
      WriteRegStr HKLM "${UNKEY}" "InstallLocation" "$OldDir"
      IfErrors failed
    ${EndIf}
  ${EndIf}
  ; Stage the complete new payload before taking the old service offline.
  ${If} $OldDir != ""
  ${AndIf} $OldDir != $INSTDIR
    nsExec::ExecToLog '"$OldDir\app\LanBridgeService.exe" uninstall'
    Pop $0
    StrCmp $0 "0" swap failed
  ${EndIf}
  IfFileExists "$INSTDIR\app\LanBridgeService.exe" 0 swap
  nsExec::ExecToLog '"$INSTDIR\app\LanBridgeService.exe" stop'
  Pop $0
  StrCmp $0 "0" 0 failed
  ClearErrors
  Rename "$INSTDIR\app" "$INSTDIR\previous"
  IfErrors restart
  swap:
  ClearErrors
  Rename "$INSTDIR\candidate" "$INSTDIR\app"
  IfErrors restore
  ; Keep the old app and uninstaller until all required writes have succeeded.
  ClearErrors
  !insertmacro RegisterApplication "$INSTDIR" "${VERSION}"
  IfErrors discard
  nsExec::ExecToLog '"$INSTDIR\app\LanBridgeService.exe" install'
  Pop $0
  StrCmp $0 "0" replaceUninstaller undoService
  replaceUninstaller:
  ; Same-volume atomic replacement. Failure leaves the original uninstaller intact.
  System::Call 'kernel32::MoveFileExW(w "$INSTDIR\app\Uninstall.exe", w "$INSTDIR\Uninstall.exe", i 9)i.r0'
  StrCmp $0 "0" undoService success
  undoService:
  nsExec::ExecToLog '"$INSTDIR\app\LanBridgeService.exe" uninstall'
  Pop $0
  StrCmp $0 "0" discard recoveryFailed
  discard:
  RMDir /r "$INSTDIR\app"
  IfFileExists "$INSTDIR\app\LanBridgeService.exe" recoveryFailed
  restore:
  ${If} $OldDir == ""
    DeleteRegKey HKLM "${UNKEY}"
    Goto failed
  ${EndIf}
  ClearErrors
  !insertmacro RegisterApplication "$OldDir" "$OldVersion"
  IfErrors recoveryFailed
  StrCmp $OldDir $INSTDIR 0 restart
  IfFileExists "$INSTDIR\previous\LanBridgeService.exe" 0 recoveryFailed
  Rename "$INSTDIR\previous" "$INSTDIR\app"
  IfErrors recoveryFailed
  restart:
  nsExec::ExecToLog '"$OldDir\app\LanBridgeService.exe" install'
  Pop $0
  StrCmp $0 "0" failed recoveryFailed
  recoveryFailed:
  MessageBox MB_OK|MB_ICONSTOP "安装中断，无法自动恢复旧版本。已保留现有文件，请退出客户端后用原安装包修复。" /SD IDOK
  SetErrorLevel 1
  Abort
  failed:
  RMDir /r "$INSTDIR\candidate"
  MessageBox MB_OK|MB_ICONSTOP "无法安装网络服务，请检查系统权限和安装详情。" /SD IDOK
  SetErrorLevel 1
  Abort
  success:
  RMDir /r "$INSTDIR\previous"
  SetOutPath "$INSTDIR\app"
  ClearErrors
  CreateShortCut "$SMPROGRAMS\${NAME}.lnk" "$INSTDIR\app\LanBridgeVPN.exe" "" "$INSTDIR\app\LanBridgeVPN.exe" 0
  CreateShortCut "$DESKTOP\${NAME}.lnk" "$INSTDIR\app\LanBridgeVPN.exe" "" "$INSTDIR\app\LanBridgeVPN.exe" 0
  IfErrors 0 +2
    MessageBox MB_OK|MB_ICONEXCLAMATION "未能创建全部快捷方式。可直接打开 $INSTDIR\app\LanBridgeVPN.exe。" /SD IDOK
  ${If} $OldDir != ""
  ${AndIf} $OldDir != $INSTDIR
    RMDir /r "$OldDir\app"
    Delete "$OldDir\Uninstall.exe"
    RMDir "$OldDir"
  ${EndIf}
SectionEnd
Section "Uninstall"
  SetOutPath "$INSTDIR"
  nsExec::ExecToLog '"$INSTDIR\app\LanBridgeService.exe" uninstall'
  Pop $0
  ${If} $0 != "0"
    MessageBox MB_OK|MB_ICONSTOP "网络设置未能安全清理。请退出客户端并重试。" /SD IDOK
    SetErrorLevel 1
    Abort
  ${EndIf}
  Delete "$SMPROGRAMS\${NAME}.lnk"
  Delete "$DESKTOP\${NAME}.lnk"
  DeleteRegKey HKLM "${UNKEY}"
  RMDir /r /REBOOTOK "$INSTDIR\app"
  Delete "$INSTDIR\Uninstall.exe"
  SetOutPath "$TEMP"
  RMDir "$INSTDIR"
SectionEnd
