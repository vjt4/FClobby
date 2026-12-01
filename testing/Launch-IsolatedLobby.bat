@echo off
setlocal
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0Launch-IsolatedLobby.ps1" %*
exit /b %errorlevel%
