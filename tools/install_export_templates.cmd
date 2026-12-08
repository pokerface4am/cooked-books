@echo off
rem Install Godot export templates (Windows x86_64 + single-threaded Web) for the pinned engine version.
rem
rem   tools\install_export_templates.cmd          install (skips if already installed)
rem   tools\install_export_templates.cmd /force   reinstall even if present
rem
rem Steps: download the .tpz (resumable, curl -C -) + SHA512-SUMS.txt from GitHub releases
rem (fallback: tuxfamily mirror), verify SHA512, extract the Windows + Web templates + version.txt
rem into %APPDATA%\Godot\export_templates\<ver>.stable\ and check version.txt.
rem The .tpz is kept in %LOCALAPPDATA%\Temp\godot_export_templates_<ver>\ so a re-run never
rem downloads twice; delete that folder to reclaim ~1.3 GB.
setlocal EnableExtensions

set "VER=4.7.2"
set "TPL_VER=%VER%.stable"
set "TPZ_NAME=Godot_v%VER%-stable_export_templates.tpz"
set "GH=https://github.com/godotengine/godot/releases/download/%VER%-stable"
set "MIRROR=https://downloads.tuxfamily.org/godotengine/%VER%"
set "DL_DIR=%LOCALAPPDATA%\Temp\godot_export_templates_%VER%"
set "TPZ=%DL_DIR%\%TPZ_NAME%"
set "SUMS=%DL_DIR%\SHA512-SUMS.txt"
set "XDIR=%DL_DIR%\extract"
set "DEST=%APPDATA%\Godot\export_templates\%TPL_VER%"
set "TAR=%SystemRoot%\System32\tar.exe"
set "CURL=%SystemRoot%\System32\curl.exe"
set "FILES=templates/windows_release_x86_64.exe templates/windows_debug_x86_64.exe templates/web_nothreads_release.zip templates/web_nothreads_debug.zip templates/version.txt"

if /I not "%~1"=="/force" call :is_installed && (
  echo [templates] already installed: %DEST%
  exit /b 0
)

if not exist "%DL_DIR%" mkdir "%DL_DIR%" || goto :fail

rem --- checksum list (small; always refresh) ---
if exist "%SUMS%" del /q "%SUMS%"
call :fetch "SHA512-SUMS.txt" "%SUMS%" || (
  echo [templates] ERROR: cannot download SHA512-SUMS.txt
  goto :fail
)
set "EXPECTED="
for /f "tokens=1" %%H in ('findstr /C:"%TPZ_NAME%" "%SUMS%"') do set "EXPECTED=%%H"
if not defined EXPECTED (
  echo [templates] ERROR: %TPZ_NAME% not listed in SHA512-SUMS.txt
  goto :fail
)
echo [templates] expected sha512: %EXPECTED%

rem --- tpz: skip download if an existing copy already verifies ---
if exist "%TPZ%" call :verify && goto :extract
echo [templates] downloading %TPZ_NAME% (~1.3 GB, resumable) ...
call :fetch "%TPZ_NAME%" "%TPZ%" || (
  echo [templates] ERROR: download failed. Re-run to resume, or see docs\dev\export.md for manual steps.
  goto :fail
)
call :verify || (
  echo [templates] ERROR: sha512 mismatch. Delete "%TPZ%" and re-run.
  goto :fail
)

:extract
echo [templates] extracting Windows + Web templates ...
if exist "%XDIR%" rmdir /s /q "%XDIR%"
mkdir "%XDIR%" || goto :fail
"%TAR%" -xf "%TPZ%" -C "%XDIR%" %FILES% || (
  echo [templates] ERROR: extraction failed
  goto :fail
)
if not exist "%DEST%" mkdir "%DEST%" || goto :fail
copy /y "%XDIR%\templates\*" "%DEST%\" >nul || goto :fail
rmdir /s /q "%XDIR%"

call :is_installed || (
  echo [templates] ERROR: post-install check failed ^(version.txt mismatch or files missing^)
  goto :fail
)
echo [templates] installed to %DEST%
dir /-c "%DEST%" | findstr /R /C:"^[0-9]"
exit /b 0

:fail
exit /b 1

rem ---------------------------------------------------------------- helpers
:is_installed
if not exist "%DEST%\windows_release_x86_64.exe" exit /b 1
if not exist "%DEST%\windows_debug_x86_64.exe" exit /b 1
if not exist "%DEST%\web_nothreads_release.zip" exit /b 1
if not exist "%DEST%\web_nothreads_debug.zip" exit /b 1
if not exist "%DEST%\version.txt" exit /b 1
set "GOT="
set /p GOT=<"%DEST%\version.txt"
if not "%GOT%"=="%TPL_VER%" exit /b 1
exit /b 0

:verify
set "ACTUAL="
for /f "usebackq delims=" %%H in (`powershell -NoProfile -NonInteractive -Command "(Get-FileHash -Algorithm SHA512 -LiteralPath '%TPZ%').Hash"`) do set "ACTUAL=%%H"
echo [templates] actual   sha512: %ACTUAL%
if /I "%ACTUAL%"=="%EXPECTED%" (
  echo [templates] sha512 OK
  exit /b 0
)
exit /b 1

rem :fetch <remote file name> <local path>  -- GitHub first, then mirror; resumes partial files
:fetch
"%CURL%" -L --fail --retry 5 --retry-delay 3 -C - -o "%~2" "%GH%/%~1" && exit /b 0
echo [templates] GitHub download failed, trying mirror %MIRROR% ...
"%CURL%" -L --fail --retry 3 --retry-delay 3 -C - -o "%~2" "%MIRROR%/%~1" && exit /b 0
exit /b 1
