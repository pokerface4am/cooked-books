@echo off
rem Regenerate data\credits.json (credits / license list) from the license files under assets\ and fonts\.
rem Usage: tools\gen_credits.cmd            write data\credits.json (nothing is written if any error is found)
rem        tools\gen_credits.cmd --check    only compare with the existing file (exit 1 if out of date)
setlocal
for %%I in ("%~dp0..") do set "REPO=%%~fI"
call "%~dp0godot.cmd" --headless --path "%REPO%" -s res://tools/gen_credits.gd -- %*
exit /b %ERRORLEVEL%
