@echo off
powershell.exe -NoProfile -STA -File "%~dp0UPDI-Programmer.ps1"
if errorlevel 1 pause
