@echo off
rem LLM playtest bot: python tools\llm_bot.py with all arguments passed through (see docs\dev\llm_bot.md).
python "%~dp0llm_bot.py" %*
exit /b %ERRORLEVEL%
