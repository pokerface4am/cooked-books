@echo off
rem Open the game window.  Usage: tools\play.cmd [--seed 123] [--difficulty strict]
rem The game opens on the title screen; --seed N pre-fills the new-game seed box, --difficulty D pre-selects
rem loose / standard / strict (default standard).  Both are passed as user args: -- --seed=N --difficulty=D.
rem --seed=N / --difficulty=D also work (cmd splits on "=", so they arrive as two args).
setlocal
rem shift also shifts %0, so remember the tools folder before parsing arguments
set "TOOLS=%~dp0"
for %%I in ("%~dp0..") do set "REPO=%%~fI"
set "USER_ARGS="
:next
if "%~1"=="" goto run
if /i "%~1"=="--seed" (
  if "%~2"=="" (
    echo play.cmd: --seed needs a number, e.g. tools\play.cmd --seed 123
    exit /b 2
  )
  set "USER_ARGS=%USER_ARGS% --seed=%~2"
  shift
  shift
  goto next
)
if /i "%~1"=="--difficulty" (
  if "%~2"=="" (
    echo play.cmd: --difficulty needs loose, standard or strict
    exit /b 2
  )
  set "USER_ARGS=%USER_ARGS% --difficulty=%~2"
  shift
  shift
  goto next
)
echo play.cmd: unknown argument "%~1".  Usage: tools\play.cmd [--seed 123] [--difficulty strict]
exit /b 2
:run
if defined USER_ARGS set "USER_ARGS=--%USER_ARGS%"
call "%TOOLS%godot.cmd" --path "%REPO%" %USER_ARGS%
exit /b %ERRORLEVEL%
