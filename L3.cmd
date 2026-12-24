@echo off
rem Double-click this file to start REC Rules on level 3.
title REC Rules L3
setlocal
set "REC_FILE="
for %%F in ("%~dp0recrules_v*.ps1") do set "REC_FILE=%%~fF"
if not defined REC_FILE goto missing
echo.
echo   Starting REC Rules L3. Click YES when Windows asks.
"%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe" -NoProfile -ExecutionPolicy Bypass -Command "try { Start-Process -FilePath (Join-Path $PSHOME 'powershell.exe') -Verb RunAs -ArgumentList ('-NoProfile -NoExit -ExecutionPolicy Bypass -File \"{0}\" -StartLevel 3' -f $env:REC_FILE) -ErrorAction Stop } catch { exit 1 }"
if errorlevel 1 goto refused
exit /b 0
:missing
echo.
echo   The script was not found next to this file.
echo   Right-click the ZIP, choose "Extract All", open the new folder, and double-click L3 there.
echo.
pause
exit /b 1
:refused
echo.
echo   It did not start. Double-click L3 again and click YES when Windows asks.
echo.
pause
exit /b 1
