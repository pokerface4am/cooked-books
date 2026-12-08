@echo off
rem Rebuild assets\3d\characters\boss.glb from tools\model_boss.py with portable Blender 4.5 LTS.
rem Usage: tools\model_boss.cmd [--out path\to\boss.glb]
rem Blender path: BLENDER env var if set, else %LOCALAPPDATA%\Programs\blender-portable\blender-4.5.14-windows-x64\blender.exe
rem After rebuilding run: tools\godot.cmd --headless --path . --import  (then tests\model_check.gd)
setlocal
if not defined BLENDER set "BLENDER=%LOCALAPPDATA%\Programs\blender-portable\blender-4.5.14-windows-x64\blender.exe"
if not exist "%BLENDER%" (
  echo model_boss.cmd: Blender not found at "%BLENDER%" - set BLENDER or see assets\3d\characters\boss_README.md
  exit /b 2
)
"%BLENDER%" --background --factory-startup --python-exit-code 1 --python "%~dp0model_boss.py" -- %*
exit /b %ERRORLEVEL%
