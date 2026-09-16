@echo off
setlocal
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0Uninstall-LET-IT-DIE-Native-Borderless.ps1"
if errorlevel 1 pause
