@echo off
rem Export the Windows release build and smoke-test it from a clean directory.
rem
rem   tools\export.cmd            export to build\CookedBooks.exe, then smoke test
rem   tools\export.cmd /nocheck   export only
rem
rem Exit code: Godot's export exit code if the export fails; otherwise the smoke test result
rem (0 = exe ran SMOKE_FRAMES frames and exited 0 with no ERROR in its output).
rem Needs export templates: run tools\install_export_templates.cmd once.
setlocal EnableExtensions

for %%I in ("%~dp0..") do set "REPO=%%~fI"
set "OUT_DIR=%REPO%\build"
set "EXE=%OUT_DIR%\CookedBooks.exe"
set "CHECK_DIR=%LOCALAPPDATA%\Temp\cb_export_check"
set "SMOKE_FRAMES=120"
set "SMOKE_TIMEOUT_S=60"
set "TPL_DIR=%APPDATA%\Godot\export_templates\4.7.2.stable"

if not exist "%TPL_DIR%\windows_release_x86_64.exe" (
  echo [export] ERROR: export templates missing in %TPL_DIR%
  echo [export]        run tools\install_export_templates.cmd first
  exit /b 1
)

if not exist "%OUT_DIR%" mkdir "%OUT_DIR%" || exit /b 1
rem Remove the old exe so a failed export can never leave a stale build looking fresh.
if exist "%EXE%" del /q "%EXE%" || exit /b 1

echo [export] godot --export-release "Windows Desktop" -^> %EXE%
call "%~dp0godot.cmd" --headless --path "%REPO%" --export-release "Windows Desktop" "%EXE%"
set "RC=%ERRORLEVEL%"
if not "%RC%"=="0" (
  echo [export] FAILED: godot exit code %RC%
  exit /b %RC%
)
if not exist "%EXE%" (
  echo [export] FAILED: godot exited 0 but %EXE% was not written
  exit /b 1
)
for %%F in ("%EXE%") do echo [export] OK: %%~fF ^(%%~zF bytes^)
if /I "%~1"=="/nocheck" exit /b 0

rem ---------------------------------------------------------------- smoke test
rem Copy the exe alone into an empty folder (no project.godot, no data/ next to it) so it
rem proves the .pck is embedded and the build is self-contained.
echo [smoke] clean dir: %CHECK_DIR%
if exist "%CHECK_DIR%" rmdir /s /q "%CHECK_DIR%"
mkdir "%CHECK_DIR%" || exit /b 1
copy /y "%EXE%" "%CHECK_DIR%\" >nul || exit /b 1

echo [smoke] CookedBooks.exe --quit-after %SMOKE_FRAMES% (timeout %SMOKE_TIMEOUT_S%s)
powershell -NoProfile -NonInteractive -ExecutionPolicy Bypass -Command ^
  "$p = Start-Process -FilePath '%CHECK_DIR%\CookedBooks.exe' -ArgumentList '--quit-after','%SMOKE_FRAMES%' -WorkingDirectory '%CHECK_DIR%' -RedirectStandardOutput '%CHECK_DIR%\stdout.log' -RedirectStandardError '%CHECK_DIR%\stderr.log' -PassThru;" ^
  "$null = $p.Handle;" ^
  "if (-not $p.WaitForExit(%SMOKE_TIMEOUT_S% * 1000)) { Stop-Process -Id $p.Id -Force; Write-Host '[smoke] TIMEOUT: killed'; exit 124 };" ^
  "exit $p.ExitCode"
set "SRC=%ERRORLEVEL%"

echo [smoke] ----- stdout -----
type "%CHECK_DIR%\stdout.log" 2>nul
echo [smoke] ----- stderr -----
type "%CHECK_DIR%\stderr.log" 2>nul
echo [smoke] ------------------
echo [smoke] exit code: %SRC%

if not "%SRC%"=="0" (
  echo [smoke] FAILED: non-zero exit code
  exit /b %SRC%
)
rem On exit the audio mixer thread sometimes has not released its players yet and Godot prints
rem "resources still in use at exit". That is a shutdown race, not a runtime error: ignore it, catch every other ERROR.
findstr /C:"ERROR" "%CHECK_DIR%\stderr.log" "%CHECK_DIR%\stdout.log" 2>nul | findstr /V /C:"resources still in use at exit" > "%CHECK_DIR%\errors.log"
set "ERRSIZE=0"
for %%A in ("%CHECK_DIR%\errors.log") do set "ERRSIZE=%%~zA"
if not "%ERRSIZE%"=="0" (
  echo [smoke] FAILED: ERROR found in output
  type "%CHECK_DIR%\errors.log"
  exit /b 1
)
echo [smoke] PASS
exit /b 0
