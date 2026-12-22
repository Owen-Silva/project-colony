@echo off
title Project Colony server
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0colony-host.ps1" -NotAtBoot
echo.
pause
