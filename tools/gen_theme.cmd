@echo off
rem Regenerate the Win95 theme: PNGs -> import -> font import params -> reimport -> win95.tres + crt_material.tres.
rem Re-runnable. Edit colors / sizes in tools\gen_theme_assets.gd, then run this.
setlocal
for %%I in ("%~dp0..") do set "REPO=%%~fI"
set "GEN=res://tools/gen_theme_assets.gd"

call "%~dp0godot.cmd" --headless --path "%REPO%" -s %GEN% -- pngs || goto :fail
call "%~dp0godot.cmd" --headless --path "%REPO%" --import >NUL 2>&1
call "%~dp0godot.cmd" --headless --path "%REPO%" -s %GEN% -- fontcfg || goto :fail
call "%~dp0godot.cmd" --headless --path "%REPO%" --import >NUL 2>&1
call "%~dp0godot.cmd" --headless --path "%REPO%" -s %GEN% -- theme || goto :fail
call "%~dp0godot.cmd" --headless --path "%REPO%" -s res://theme/theme_check.gd || goto :fail
echo gen_theme: OK
exit /b 0

:fail
echo gen_theme: FAILED
exit /b 1
