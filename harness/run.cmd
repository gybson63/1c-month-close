@echo off
oscript -encoding=utf-8 "%~dp0run.os" %*
exit /b %ERRORLEVEL%
