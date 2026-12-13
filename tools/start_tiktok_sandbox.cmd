@echo off
powershell.exe -NoLogo -NoProfile -File "%~dp0start_tiktok_sandbox.ps1"
if errorlevel 1 pause
