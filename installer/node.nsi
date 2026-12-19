; Copyright (c) 2026 Alex313031

; NSIS installer for Node.js for Legacy Windows.
;
; Why this exists beside the MSI: the MSI is built with WiX 4, and the custom
; action DLLs WiX 4 puts inside every package cannot be loaded before Vista.
; An installer made by NSIS 3 runs on everything from XP to 11, so this is the
; one for XP and Server 2003, and it works on the later systems as well.
;
; It installs what the MSI installs, in the same places: the same directory,
; the same SOFTWARE\Node.js registry key, the same two PATH entries. The one
; thing left out is "Install Additional Tools for Node.js", which is a script
; that fetches Chocolatey and Visual Studio and has nothing to offer here.
;
; Built by build_node.sh --dist when makensis is on PATH. By hand:
;
;   makensis -DVERSION=24.24.0 -DARCH=x86 -DSRCDIR=<staged package>
;            -DOUTFILE=<result.exe> [-DICON=<node.ico>] node.nsi
;
; SRCDIR is the directory vcbuild's `package` step stages, the one that is
; zipped into node-v<version>-win-<arch>.zip. Unpacking that zip gives the
; same thing.
;
; Needs NSIS 3.03 or later (for IntPtrOp), and nothing that NSIS does not
; bring with it: the only plugins used are System and UserInfo.

!ifndef VERSION
  !error "VERSION is not defined, e.g. -DVERSION=24.24.0"
!endif
!ifndef ARCH
  !error "ARCH is not defined: -DARCH=x86 or -DARCH=x64"
!endif
!ifndef SRCDIR
  !error "SRCDIR is not defined: the staged node-v<version>-win-<arch> directory"
!endif
!ifndef OUTFILE
  !define OUTFILE "node-v${VERSION}-${ARCH}-setup.exe"
!endif
!if "${ARCH}" != "x86"
  !if "${ARCH}" != "x64"
    !error "ARCH must be x86 or x64"
  !endif
!endif

Unicode true
SetCompressor /SOLID lzma
RequestExecutionLevel admin
ManifestSupportedOS all
ManifestDPIAware true

!include "MUI2.nsh"
!include "LogicLib.nsh"
!include "WinVer.nsh"
!include "x64.nsh"
!include "FileFunc.nsh"

!define PRODUCT "Node.js"
!define PUBLISHER "Alex313031"
!define WEBSITE "https://github.com/Alex313031/node-legacy"
; The key the MSI uses too, so that either installer finds the other's
; directory and so that tools which look for Node here keep finding it.
!define NODE_KEY "SOFTWARE\Node.js"
!define UNINST_KEY "Software\Microsoft\Windows\CurrentVersion\Uninstall\Node.js"
!define SYS_ENV_KEY "SYSTEM\CurrentControlSet\Control\Session Manager\Environment"
!define USER_ENV_KEY "Environment"

; winnt.h and winreg.h values the System calls below need.
!define ROOT_HKCU 0x80000001
!define ROOT_HKLM 0x80000002
!define REG_ACCESS 0x3 ; KEY_QUERY_VALUE | KEY_SET_VALUE
!define ERROR_FILE_NOT_FOUND 2

Name "${PRODUCT} ${VERSION} (${ARCH})"
OutFile "${OUTFILE}"
; Left empty so that .onInit can tell a directory given with /D= from the
; default, and prefer an existing installation's directory to the default.
InstallDir ""
BrandingText "${PRODUCT} ${VERSION} for Legacy Windows"
ShowInstDetails show
ShowUninstDetails show

VIProductVersion "${VERSION}.0"
VIAddVersionKey "ProductName" "${PRODUCT}"
VIAddVersionKey "ProductVersion" "${VERSION}"
VIAddVersionKey "FileVersion" "${VERSION}"
VIAddVersionKey "FileDescription" "${PRODUCT} ${VERSION} (${ARCH}) for Legacy Windows"
VIAddVersionKey "CompanyName" "${PUBLISHER}"
VIAddVersionKey "LegalCopyright" "Node.js contributors. MIT license."

Var NpmGlobalDir ; %APPDATA%\npm of the user running the installer

!ifdef ICON
  !define MUI_ICON "${ICON}"
  !define MUI_UNICON "${ICON}"
!endif
!define MUI_ABORTWARNING
!define MUI_COMPONENTSPAGE_SMALLDESC

!insertmacro MUI_PAGE_WELCOME
!insertmacro MUI_PAGE_LICENSE "${SRCDIR}\LICENSE"
!insertmacro MUI_PAGE_COMPONENTS
!insertmacro MUI_PAGE_DIRECTORY
!insertmacro MUI_PAGE_INSTFILES
!insertmacro MUI_PAGE_FINISH

!insertmacro MUI_UNPAGE_CONFIRM
!insertmacro MUI_UNPAGE_INSTFILES

!insertmacro MUI_LANGUAGE "English"

; ---------------------------------------------------------------------------
; PATH editing
;
; Done with direct registry calls and never through an NSIS variable. An NSIS
; string holds 1023 characters in the standard build, and a PATH longer than
; that read with ReadRegStr comes back empty or cut short; writing the result
; back is how installers destroy a machine's PATH. Here the value only ever
; lives in a buffer sized from what the registry says it holds.
;
; Both functions take, on the stack (pushed in this order):
;   root key (ROOT_HKLM or ROOT_HKCU), subkey, directory
; The directory is matched as a whole entry, with or without a trailing
; backslash (the MSI writes it with one), and without regard to case.
;
; They work on a copy laid out as ";<value>;" so that every entry, first and
; last included, has a semicolon on each side and one search finds all of
; them. If anything about the value is unexpected -- it cannot be read, or it
; is not a string -- they leave it exactly as it was.
; ---------------------------------------------------------------------------

!macro PATH_FUNCTIONS un
; Strips trailing semicolons from the string at $7, never going below one
; character. Uses $8 and $9.
Function ${un}PathTrim
  ${Do}
    System::Call 'kernel32::lstrlenW(p r7) i .r8'
    ${If} $8 <= 1
      ${ExitDo}
    ${EndIf}
    IntOp $8 $8 - 1
    IntOp $8 $8 * 2
    IntPtrOp $9 $7 + $8
    System::Call '*$9(&i2 .r8)'
    ${If} $8 != 59 ; ';'
      ${ExitDo}
    ${EndIf}
    System::Call '*$9(&i2 0)'
  ${Loop}
FunctionEnd

; Opens the key and reads Path into a new buffer as ";<value>;".
; In:  $0 root, $1 subkey, $2 directory
; Out: $3 key handle, $5 value type, $7 buffer; $4 is "ok" on success.
; On failure nothing is left open or allocated.
Function ${un}PathLoad
  StrCpy $3 0
  StrCpy $7 0
  System::Call 'advapi32::RegOpenKeyExW(p r0, w r1, i 0, i ${REG_ACCESS}, *p .r3) i .r4'
  ${If} $4 != 0
    StrCpy $4 "open"
    Return
  ${EndIf}
  StrCpy $5 2 ; REG_EXPAND_SZ, for a value that does not exist yet
  StrCpy $6 0
  System::Call 'advapi32::RegQueryValueExW(p r3, w "Path", p 0, *i .r8, p 0, *i 0 r9) i .r4'
  ${If} $4 == 0
    StrCpy $5 $8
    StrCpy $6 $9
    ${If} $5 != 1
    ${AndIf} $5 != 2
      System::Call 'advapi32::RegCloseKey(p r3)'
      StrCpy $4 "type"
      Return
    ${EndIf}
  ${ElseIf} $4 != ${ERROR_FILE_NOT_FOUND}
    System::Call 'advapi32::RegCloseKey(p r3)'
    StrCpy $4 "query"
    Return
  ${EndIf}
  ; Room for the value, both added semicolons, ";<directory>\" and the
  ; terminator. System::Alloc zeroes it, which is also what terminates a
  ; registry string stored without its terminator.
  StrLen $8 $2
  IntOp $8 $8 * 2
  IntOp $8 $8 + $6
  IntOp $8 $8 + 64
  System::Alloc $8
  Pop $7
  ${If} $7 == 0
    System::Call 'advapi32::RegCloseKey(p r3)'
    StrCpy $4 "memory"
    Return
  ${EndIf}
  System::Call 'kernel32::lstrcpyW(p r7, w ";")'
  ${If} $6 > 0
    IntPtrOp $8 $7 + 2
    System::Call 'advapi32::RegQueryValueExW(p r3, w "Path", p 0, p 0, p r8, *i r6 r9) i .r4'
    ${If} $4 != 0
      System::Free $7
      System::Call 'advapi32::RegCloseKey(p r3)'
      StrCpy $4 "read"
      Return
    ${EndIf}
  ${EndIf}
  System::Call 'kernel32::lstrcatW(p r7, w ";")'
  StrCpy $4 "ok"
FunctionEnd

; Writes the buffer at $7 back, without the semicolons PathLoad added, then
; frees it and closes the key. A value that has become empty is deleted.
Function ${un}PathStore
  Call ${un}PathTrim
  System::Call 'kernel32::lstrlenW(p r7) i .r8'
  ${If} $8 <= 1
    System::Call 'advapi32::RegDeleteValueW(p r3, w "Path")'
  ${Else}
    IntPtrOp $9 $7 + 2
    IntOp $8 $8 * 2 ; (length - 1 + terminator) characters, in bytes
    System::Call 'advapi32::RegSetValueExW(p r3, w "Path", i 0, i r5, p r9, i r8) i .r4'
  ${EndIf}
  System::Free $7
  System::Call 'advapi32::RegCloseKey(p r3)'
FunctionEnd

; Adding is the installer's job and removing the uninstaller's; each gets
; only its own, or makensis warns about the unused one.
!if "${un}" == ""
Function ${un}PathAdd
  Exch $2 ; directory
  Exch
  Exch $1 ; subkey
  Exch 2
  Exch $0 ; root
  Push $3
  Push $4
  Push $5
  Push $6
  Push $7
  Push $8
  Push $9

  Call ${un}PathLoad
  ${If} $4 == "ok"
    ; Through registers, not written into the call: a directory name can hold
    ; parentheses and commas, which mean something to System::Call.
    StrCpy $8 ";$2;"
    StrCpy $9 ";$2\;"
    System::Call 'shlwapi::StrStrIW(p r7, w r8) p .r8'
    System::Call 'shlwapi::StrStrIW(p r7, w r9) p .r9'
    ${If} $8 != 0
    ${OrIf} $9 != 0
      ; Already there.
      System::Free $7
      System::Call 'advapi32::RegCloseKey(p r3)'
    ${Else}
      Call ${un}PathTrim
      ; Trimmed down to the one leading semicolon means the value was empty,
      ; and the directory becomes all of it.
      System::Call 'kernel32::lstrlenW(p r7) i .r8'
      ${If} $8 <= 1
        StrCpy $8 "$2"
      ${Else}
        StrCpy $8 ";$2"
      ${EndIf}
      System::Call 'kernel32::lstrcatW(p r7, w r8)'
      Call ${un}PathStore
    ${EndIf}
  ${Else}
    DetailPrint "PATH left unchanged ($4): $1"
  ${EndIf}

  Pop $9
  Pop $8
  Pop $7
  Pop $6
  Pop $5
  Pop $4
  Pop $3
  Pop $0
  Pop $1
  Pop $2
FunctionEnd

!else
; Removes every ";<needle>;" from the buffer at $7, leaving one semicolon in
; its place. The needle is on the stack, without the semicolons. Sets $6 to 1
; if it removed anything. Uses $8 and $9.
Function ${un}PathCut
  Exch $4
  Push $0
  ${Do}
    StrCpy $8 ";$4;"
    System::Call 'shlwapi::StrStrIW(p r7, w r8) p .r8'
    ${If} $8 == 0
      ${ExitDo}
    ${EndIf}
    ; Everything from the entry's trailing semicolon on, terminator included,
    ; moves down over its leading one. The two ranges overlap.
    StrLen $9 $4
    IntOp $9 $9 + 1
    IntOp $9 $9 * 2
    IntPtrOp $9 $8 + $9
    System::Call 'kernel32::lstrlenW(p r9) i .r0'
    IntOp $0 $0 + 1
    IntOp $0 $0 * 2
    System::Call 'kernel32::RtlMoveMemory(p r8, p r9, i r0)'
    StrCpy $6 1
  ${Loop}
  Pop $0
  Pop $4
FunctionEnd

Function ${un}PathRemove
  Exch $2 ; directory
  Exch
  Exch $1 ; subkey
  Exch 2
  Exch $0 ; root
  Push $3
  Push $4
  Push $5
  Push $6
  Push $7
  Push $8
  Push $9

  Call ${un}PathLoad
  ${If} $4 == "ok"
    StrCpy $6 0
    Push "$2"
    Call ${un}PathCut
    Push "$2\"
    Call ${un}PathCut
    ${If} $6 == 1
      Call ${un}PathStore
    ${Else}
      System::Free $7
      System::Call 'advapi32::RegCloseKey(p r3)'
    ${EndIf}
  ${Else}
    DetailPrint "PATH left unchanged ($4): $1"
  ${EndIf}

  Pop $9
  Pop $8
  Pop $7
  Pop $6
  Pop $5
  Pop $4
  Pop $3
  Pop $0
  Pop $1
  Pop $2
FunctionEnd

!endif

; Tells running programs, Explorer above all, that the environment changed, so
; that a command prompt opened afterwards sees the new PATH without a logoff.
Function ${un}PathBroadcast
  SendMessage ${HWND_BROADCAST} ${WM_SETTINGCHANGE} 0 "STR:Environment" /TIMEOUT=5000
FunctionEnd
!macroend

!insertmacro PATH_FUNCTIONS ""
!insertmacro PATH_FUNCTIONS "un."

; ---------------------------------------------------------------------------
; Shared start-up checks
; ---------------------------------------------------------------------------

!macro REQUIRE_ADMIN
  UserInfo::GetAccountType
  Pop $0
  ${If} $0 != "Admin"
    MessageBox MB_OK|MB_ICONSTOP "Administrator rights are needed. Log on as an administrator and run this again." /SD IDOK
    SetErrorLevel 740 ; ERROR_ELEVATION_REQUIRED
    Quit
  ${EndIf}
!macroend

!macro USE_NATIVE_REGISTRY
  ; A 64-bit Node belongs in the 64-bit registry, where the x64 MSI puts it.
  ; The installer itself is a 32-bit program whatever it installs.
  !if "${ARCH}" == "x64"
    SetRegView 64
  !endif
!macroend

Function .onInit
  ${IfNot} ${AtLeastWinXP}
    MessageBox MB_OK|MB_ICONSTOP "${PRODUCT} ${VERSION} needs Windows XP or later." /SD IDOK
    Abort
  ${EndIf}
  !if "${ARCH}" == "x64"
    ${IfNot} ${RunningX64}
      MessageBox MB_OK|MB_ICONSTOP "This is the 64-bit ${PRODUCT}, and this Windows is 32-bit. Use the x86 installer." /SD IDOK
      Abort
    ${EndIf}
  !endif
  !insertmacro REQUIRE_ADMIN
  !insertmacro USE_NATIVE_REGISTRY

  ; Before SetShellVarContext all, after which $APPDATA is the machine's.
  SetShellVarContext current
  StrCpy $NpmGlobalDir "$APPDATA\npm"

  ; Where an earlier installation is, if there is one.
  ReadRegStr $0 HKLM "${NODE_KEY}" "InstallPath"
  ${If} $0 != ""
    ; The MSI writes it with a trailing backslash.
    StrCpy $1 $0 1 -1
    ${If} $1 == "\"
      StrCpy $0 $0 -1
    ${EndIf}
  ${EndIf}

  ${If} $INSTDIR == ""
    ${If} $0 != ""
      StrCpy $INSTDIR $0
    ${Else}
      !if "${ARCH}" == "x64"
        StrCpy $INSTDIR "$PROGRAMFILES64\nodejs"
      !else
        StrCpy $INSTDIR "$PROGRAMFILES\nodejs"
      !endif
    ${EndIf}
  ${EndIf}

  ; A Node.js that is registered but was not put there by this installer came
  ; from the MSI. Installing over it leaves Windows Installer believing it
  ; still owns files this has replaced, and two entries in Add or Remove
  ; Programs, so say so and let the user decide.
  ${If} $0 != ""
    ReadRegStr $1 HKLM "${UNINST_KEY}" "UninstallString"
    ${If} $1 == ""
      MessageBox MB_YESNO|MB_ICONEXCLAMATION "A ${PRODUCT} installed by the MSI installer was found in:$\r$\n$\r$\n$0$\r$\n$\r$\nIt is best to uninstall that one first, from Add or Remove Programs. Install anyway?" /SD IDYES IDYES +2
      Abort
    ${EndIf}
  ${EndIf}
FunctionEnd

Function un.onInit
  !insertmacro REQUIRE_ADMIN
  !insertmacro USE_NATIVE_REGISTRY
FunctionEnd

; ---------------------------------------------------------------------------
; Install
; ---------------------------------------------------------------------------

Section "Node.js runtime" SecRuntime
  SectionIn RO
  SetShellVarContext all
  SetOutPath "$INSTDIR"
  File "${SRCDIR}\node.exe"
  File "${SRCDIR}\nodevars.bat"
  File "${SRCDIR}\LICENSE"
  File "${SRCDIR}\README.md"
  File "${SRCDIR}\CHANGELOG.md"

  WriteRegStr HKLM "${NODE_KEY}" "InstallPath" "$INSTDIR\"
  WriteRegStr HKLM "${NODE_KEY}" "Version" "${VERSION}"

  WriteUninstaller "$INSTDIR\uninstall.exe"
  WriteRegStr HKLM "${UNINST_KEY}" "DisplayName" "${PRODUCT} ${VERSION} (${ARCH})"
  WriteRegStr HKLM "${UNINST_KEY}" "DisplayVersion" "${VERSION}"
  WriteRegStr HKLM "${UNINST_KEY}" "Publisher" "${PUBLISHER}"
  WriteRegStr HKLM "${UNINST_KEY}" "URLInfoAbout" "${WEBSITE}"
  WriteRegStr HKLM "${UNINST_KEY}" "DisplayIcon" "$INSTDIR\node.exe"
  WriteRegStr HKLM "${UNINST_KEY}" "InstallLocation" "$INSTDIR"
  WriteRegStr HKLM "${UNINST_KEY}" "UninstallString" '"$INSTDIR\uninstall.exe"'
  WriteRegStr HKLM "${UNINST_KEY}" "QuietUninstallString" '"$INSTDIR\uninstall.exe" /S'
  WriteRegDWORD HKLM "${UNINST_KEY}" "NoModify" 1
  WriteRegDWORD HKLM "${UNINST_KEY}" "NoRepair" 1
SectionEnd

Section "npm package manager" SecNpm
  SetOutPath "$INSTDIR"
  File "${SRCDIR}\npm"
  File "${SRCDIR}\npm.cmd"
  File "${SRCDIR}\npm.ps1"
  File "${SRCDIR}\npx"
  File "${SRCDIR}\npx.cmd"
  File "${SRCDIR}\npx.ps1"
  ; Cleared first: this directory is wholly npm's own, and a file an older
  ; npm had and this one does not would otherwise stay behind and be loaded.
  ; Packages installed with -g are not in here; they are under %APPDATA%\npm.
  RMDir /r "$INSTDIR\node_modules\npm"
  SetOutPath "$INSTDIR\node_modules"
  File /r "${SRCDIR}\node_modules\npm"
  ; The same builtin config the MSI adds, and the reason global packages go to
  ; the user's profile and not into Program Files. npm expands the variable.
  FileOpen $0 "$INSTDIR\node_modules\npm\npmrc" w
  FileWrite $0 "prefix=$${APPDATA}\npm$\n"
  FileClose $0
SectionEnd

Section "corepack manager" SecCorepack
  SetOutPath "$INSTDIR"
  File "${SRCDIR}\corepack"
  File "${SRCDIR}\corepack.cmd"
  RMDir /r "$INSTDIR\node_modules\corepack"
  SetOutPath "$INSTDIR\node_modules"
  File /r "${SRCDIR}\node_modules\corepack"
SectionEnd

Section "Start Menu shortcuts" SecShortcuts
  SetShellVarContext all
  ; Shortcuts start in the directory that is current when they are made.
  SetOutPath "$INSTDIR"
  CreateDirectory "$SMPROGRAMS\Node.js"
  CreateShortcut "$SMPROGRAMS\Node.js\Node.js.lnk" "$INSTDIR\node.exe"
  ReadEnvStr $0 ComSpec
  CreateShortcut "$SMPROGRAMS\Node.js\Node.js command prompt.lnk" "$0" '/k "$INSTDIR\nodevars.bat"'
  CreateShortcut "$SMPROGRAMS\Node.js\Uninstall Node.js.lnk" "$INSTDIR\uninstall.exe"
  WriteINIStr "$SMPROGRAMS\Node.js\Node.js website.url" "InternetShortcut" "URL" "https://nodejs.org/"
  WriteINIStr "$SMPROGRAMS\Node.js\Node.js documentation.url" "InternetShortcut" "URL" "https://nodejs.org/docs/v${VERSION}/api/"
SectionEnd

SectionGroup /e "Add to PATH" SecPath
  Section "Node.js and npm" SecPathNode
    Push ${ROOT_HKLM}
    Push "${SYS_ENV_KEY}"
    Push "$INSTDIR"
    Call PathAdd
    ; Recorded so that uninstalling only takes back what was added here.
    WriteRegStr HKLM "${NODE_KEY}\Components" "EnvironmentPathNode" "$INSTDIR"
  SectionEnd

  Section "npm modules" SecPathNpm
    ; The current user's PATH: the directory is in that user's profile. It is
    ; the user who is running the installer, as it is for the MSI.
    Push ${ROOT_HKCU}
    Push "${USER_ENV_KEY}"
    Push "$NpmGlobalDir"
    Call PathAdd
    WriteRegStr HKCU "${NODE_KEY}\Components" "EnvironmentPathNpmModules" "$NpmGlobalDir"
  SectionEnd
SectionGroupEnd

Section "-Finish"
  Call PathBroadcast
  ${GetSize} "$INSTDIR" "/S=0K" $0 $1 $2
  WriteRegDWORD HKLM "${UNINST_KEY}" "EstimatedSize" $0
SectionEnd

!insertmacro MUI_FUNCTION_DESCRIPTION_BEGIN
  !insertmacro MUI_DESCRIPTION_TEXT ${SecRuntime} "The Node.js runtime (node.exe)."
  !insertmacro MUI_DESCRIPTION_TEXT ${SecNpm} "npm, the package manager for Node.js."
  !insertmacro MUI_DESCRIPTION_TEXT ${SecCorepack} "corepack, which manages versions of yarn and pnpm."
  !insertmacro MUI_DESCRIPTION_TEXT ${SecShortcuts} "Start Menu entries for Node.js, a command prompt set up for it, and its website and documentation."
  !insertmacro MUI_DESCRIPTION_TEXT ${SecPath} "Lets node, npm and globally installed packages be run from any command prompt."
  !insertmacro MUI_DESCRIPTION_TEXT ${SecPathNode} "Adds the installation directory to the PATH of every user."
  !insertmacro MUI_DESCRIPTION_TEXT ${SecPathNpm} "Adds the directory npm installs global packages in to your own PATH."
!insertmacro MUI_FUNCTION_DESCRIPTION_END

; ---------------------------------------------------------------------------
; Uninstall
;
; Removes what was installed, by name. $INSTDIR itself is only removed if that
; leaves it empty: it is never deleted recursively, because the directory is
; the user's choice and may hold things that are not ours.
; ---------------------------------------------------------------------------

Section "Uninstall"
  SetShellVarContext all

  ReadRegStr $0 HKLM "${NODE_KEY}\Components" "EnvironmentPathNode"
  ${If} $0 != ""
    Push ${ROOT_HKLM}
    Push "${SYS_ENV_KEY}"
    Push "$0"
    Call un.PathRemove
  ${EndIf}
  ReadRegStr $0 HKCU "${NODE_KEY}\Components" "EnvironmentPathNpmModules"
  ${If} $0 != ""
    Push ${ROOT_HKCU}
    Push "${USER_ENV_KEY}"
    Push "$0"
    Call un.PathRemove
  ${EndIf}
  Call un.PathBroadcast

  Delete "$SMPROGRAMS\Node.js\Node.js.lnk"
  Delete "$SMPROGRAMS\Node.js\Node.js command prompt.lnk"
  Delete "$SMPROGRAMS\Node.js\Uninstall Node.js.lnk"
  Delete "$SMPROGRAMS\Node.js\Node.js website.url"
  Delete "$SMPROGRAMS\Node.js\Node.js documentation.url"
  RMDir "$SMPROGRAMS\Node.js"

  Delete "$INSTDIR\node.exe"
  Delete "$INSTDIR\nodevars.bat"
  Delete "$INSTDIR\LICENSE"
  Delete "$INSTDIR\README.md"
  Delete "$INSTDIR\CHANGELOG.md"
  Delete "$INSTDIR\npm"
  Delete "$INSTDIR\npm.cmd"
  Delete "$INSTDIR\npm.ps1"
  Delete "$INSTDIR\npx"
  Delete "$INSTDIR\npx.cmd"
  Delete "$INSTDIR\npx.ps1"
  Delete "$INSTDIR\corepack"
  Delete "$INSTDIR\corepack.cmd"
  RMDir /r "$INSTDIR\node_modules\npm"
  RMDir /r "$INSTDIR\node_modules\corepack"
  RMDir "$INSTDIR\node_modules"
  Delete "$INSTDIR\uninstall.exe"
  RMDir "$INSTDIR"

  DeleteRegKey HKLM "${NODE_KEY}"
  DeleteRegKey HKCU "${NODE_KEY}"
  DeleteRegKey HKLM "${UNINST_KEY}"
SectionEnd
