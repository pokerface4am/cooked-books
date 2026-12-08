@echo off
rem Thin wrapper: python tools\sim.py with all arguments passed through.
python "%~dp0sim.py" %*
exit /b %ERRORLEVEL%
