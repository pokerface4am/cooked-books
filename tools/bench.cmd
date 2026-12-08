@echo off
rem Evaluator benchmark: fixed 12-card board, 100000 evaluate calls.
setlocal
for %%I in ("%~dp0..") do set "REPO=%%~fI"
call "%~dp0godot.cmd" --headless --path "%REPO%" --import >NUL 2>&1
call "%~dp0godot.cmd" --headless --path "%REPO%" -s res://src/bot/bench.gd -- %*
exit /b %ERRORLEVEL%
