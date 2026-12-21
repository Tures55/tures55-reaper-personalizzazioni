@echo off
rem Installa le personalizzazioni di REAPER (chiudi REAPER prima)
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0installa.ps1" %*
pause
