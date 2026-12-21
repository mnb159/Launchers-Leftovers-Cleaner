@echo off
rem Starts RunnerCacheCleaner.ps1 from this folder. Add -ListOnly to only list.
if not exist "%~dp0RunnerCacheCleaner.ps1" (
  echo RunnerCacheCleaner.ps1 is missing. Keep both files in the same folder.
  pause
  exit /b 1
)
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0RunnerCacheCleaner.ps1" %*
pause
