@echo off
rem Open the game (same as tools\play.cmd: the main scene is now the 3D office root src/office/game_root.tscn).
rem Usage: tools\office.cmd [--seed 123] [--difficulty strict]   -- play it (arguments go to play.cmd)
rem        tools\office.cmd --capture <dir>  -- scripted walkthrough, saves screenshots + prints FPS / AA check
setlocal
set "TOOLS=%~dp0"
for %%I in ("%~dp0..") do set "REPO=%%~fI"
if /i "%~1"=="--capture" (
  if "%~2"=="" (
    echo office.cmd: --capture needs an output folder
    exit /b 2
  )
  call "%TOOLS%godot.cmd" --path "%REPO%" -s res://src/office/capture.gd -- "--out=%~2"
  exit /b %ERRORLEVEL%
)
call "%TOOLS%play.cmd" %*
exit /b %ERRORLEVEL%
