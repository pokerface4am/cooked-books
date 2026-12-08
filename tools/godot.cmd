@echo off
rem Godot wrapper: finds Godot 4.7.2 and passes all arguments through.
rem Lookup order: GODOT env var -> godot console exe on PATH -> winget install under %LOCALAPPDATA%.
rem Prefer the *_console.exe build so output and exit codes reach the terminal.
setlocal
if defined GODOT goto :run
for %%N in (Godot_v4.7.2-stable_win64_console.exe godot.exe) do (
  if not defined GODOT for /f "delims=" %%P in ('where %%N 2^>nul') do if not defined GODOT set "GODOT=%%P"
)
if defined GODOT goto :run
for /d %%D in ("%LOCALAPPDATA%\Microsoft\WinGet\Packages\GodotEngine.GodotEngine*") do (
  if exist "%%~fD\Godot_v4.7.2-stable_win64_console.exe" set "GODOT=%%~fD\Godot_v4.7.2-stable_win64_console.exe"
)
if defined GODOT goto :run
echo godot.cmd: Godot 4.7.2 not found. Set the GODOT environment variable to the Godot executable. 1>&2
exit /b 9009
:run
"%GODOT%" %*
exit /b %ERRORLEVEL%
