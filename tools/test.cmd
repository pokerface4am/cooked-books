@echo off
rem Run all headless tests.  Usage: tools\test.cmd [--filter=substring]
rem Step 1 runs --import to refresh the global class_name cache (output discarded).
rem Step 2 runs the unit tests (tests/test_*.gd); --filter applies here only.
rem Step 3 runs the UI smoke test (instantiates src/ui/main.tscn and plays a full run).
rem Step 4 runs the root-scene smoke test (src/office/game_root.tscn: room / sit / stand, input routing).
rem Step 5 runs the shell smoke test (title / pause / settings / confirm, Esc chain, tree pause; career slots:
rem   new-career page, slot list, delete, legacy migration via smoke_slots.gd; meta / daily via smoke_archive.gd).
rem Step 6 runs the save smoke test (autosave after every command, restart + enter slot, run end, corrupt save;
rem   pending difficulty next season + debt quota bonus via smoke_save_career.gd).
rem Step 7 runs the story smoke test (StoryRunner: boss lines from data, inbox panel, endings, career endings, cycles).
rem Step 8 runs the item smoke test (room spawns, pick-up, drawer panel, coffee / whiteout / shredder / key, reload).
rem All steps always run; exit code is the first non-zero of unit, UI smoke, office smoke, shell smoke, save smoke, story smoke,
rem item smoke.
setlocal
for %%I in ("%~dp0..") do set "REPO=%%~fI"
call "%~dp0godot.cmd" --headless --path "%REPO%" --import >NUL 2>&1
call "%~dp0godot.cmd" --headless --path "%REPO%" -s res://tests/run_tests.gd -- %*
set "UNIT_RC=%ERRORLEVEL%"
call "%~dp0godot.cmd" --headless --path "%REPO%" -s res://tests/smoke_ui.gd
set "SMOKE_RC=%ERRORLEVEL%"
call "%~dp0godot.cmd" --headless --path "%REPO%" -s res://tests/smoke_office.gd
set "OFFICE_RC=%ERRORLEVEL%"
call "%~dp0godot.cmd" --headless --path "%REPO%" -s res://tests/smoke_shell.gd
set "SHELL_RC=%ERRORLEVEL%"
call "%~dp0godot.cmd" --headless --path "%REPO%" -s res://tests/smoke_save.gd
set "SAVE_RC=%ERRORLEVEL%"
call "%~dp0godot.cmd" --headless --path "%REPO%" -s res://tests/smoke_story.gd
set "STORY_RC=%ERRORLEVEL%"
call "%~dp0godot.cmd" --headless --path "%REPO%" -s res://tests/smoke_items.gd
set "ITEMS_RC=%ERRORLEVEL%"
if not "%UNIT_RC%"=="0" exit /b %UNIT_RC%
if not "%SMOKE_RC%"=="0" exit /b %SMOKE_RC%
if not "%OFFICE_RC%"=="0" exit /b %OFFICE_RC%
if not "%SHELL_RC%"=="0" exit /b %SHELL_RC%
if not "%SAVE_RC%"=="0" exit /b %SAVE_RC%
if not "%STORY_RC%"=="0" exit /b %STORY_RC%
exit /b %ITEMS_RC%
