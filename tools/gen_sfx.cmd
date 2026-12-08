@echo off
rem Synthesize all sound effects / ambience / music into assets\audio (headless, deterministic).
rem Usage: tools\gen_sfx.cmd     then run tools\test.cmd (its first step re-imports the new files).
setlocal
for %%I in ("%~dp0..") do set "REPO=%%~fI"
call "%~dp0godot.cmd" --headless --path "%REPO%" -s res://tools/gen_sfx.gd
exit /b %ERRORLEVEL%
