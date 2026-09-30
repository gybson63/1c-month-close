@echo off
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0configure-live.ps1" %*
exit /b %ERRORLEVEL%
