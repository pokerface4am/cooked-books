@echo off
rem Open the Win95 theme preview window.  Add "-- --shot" to save theme\preview.png and quit.
setlocal
for %%I in ("%~dp0..") do set "REPO=%%~fI"
call "%~dp0godot.cmd" --path "%REPO%" res://theme/theme_preview.tscn %*
exit /b %ERRORLEVEL%
