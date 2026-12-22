@echo off
title Project Colony server
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0colony-host.ps1" -Status
echo.
pause
