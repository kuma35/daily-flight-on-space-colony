@echo off
rem go2.bat: do the edit tools and the play zip (run.bat) agree on where user:// is? ASCII only.
rem   PowerShell:  & "Microsoft.PowerShell.Core\FileSystem::\\tsclient\xfer\win-tools-kit\go2.bat"
rem   another play folder:  ... go2.bat D:\somewhere\daily-flight-play
rem run.bat sets APPDATA=<play>\userdata, so the game's user:// is <play>\userdata\Godot\app_userdata\Daily Flight on Space Colony.
rem Nothing in the play folder is changed (read only). Result: C:\dfsc_tools_results\go2-<stamp>.txt and the share's results folder.
setlocal
set "KIT=%~dp0"
if not exist "%KIT%go2.bat" set "KIT=\\tsclient\xfer\win-tools-kit\"
set "KITD=%KIT:~0,-1%"
for %%p in ("%KITD%\..") do set "SHARE=%%~fp"
set "PLAY=%~1"
if "%PLAY%"=="" set "PLAY=C:\work\daily-flight-play"
cd /d C:\
rem B and C must see the default location, so ignore a FLIGHT_PLAY left in the calling window.
set "FLIGHT_PLAY="
if not exist "C:\dfsc_tools\daily-flight-tools\tools.bat" (
  echo The tools are not unpacked. Run go.bat first.
  exit /b 1
)
if not exist "%PLAY%\run.bat" (
  echo run.bat not found in %PLAY%
  exit /b 1
)
for /f %%t in ('powershell -NoProfile -Command "Get-Date -Format yyyyMMdd-HHmm"') do set "STAMP=%%t"
if not exist "C:\dfsc_tools_results" mkdir "C:\dfsc_tools_results"
set "OUT=C:\dfsc_tools_results\go2-%STAMP%.txt"
set "UD=%PLAY%\userdata\Godot\app_userdata\Daily Flight on Space Colony"
echo === play folder: %PLAY% > "%OUT%"
echo === the game's user:// should be: %UD% >> "%OUT%"
if exist "%UD%" (echo exists: yes >> "%OUT%") else (echo exists: NO - run the game once, then run this again >> "%OUT%")
echo --- top level of user:// >> "%OUT%"
dir /b "%UD%" >> "%OUT%" 2>&1
echo --- terrain\ (the game reads these slots) >> "%OUT%"
dir /b "%UD%\terrain" >> "%OUT%" 2>&1
echo --- run.bat lines that set the data folder >> "%OUT%"
findstr /i "APPDATA XDG_DATA_HOME" "%PLAY%\run.bat" >> "%OUT%" 2>&1
cd /d "C:\dfsc_tools\daily-flight-tools"
echo. >> "%OUT%"
echo === A: tools with FLIGHT_USERDATA = the game's user:// (what a user must set) >> "%OUT%"
set "FLIGHT_USERDATA=%UD%"
call tools.bat python tools\city_slots.py slots >> "%OUT%" 2>&1
echo === B: tools with NO FLIGHT_USERDATA but APPDATA as run.bat sets it >> "%OUT%"
set "FLIGHT_USERDATA="
set "APPDATA0=%APPDATA%"
set "APPDATA=%PLAY%\userdata"
call tools.bat python tools\city_slots.py slots >> "%OUT%" 2>&1
echo === C: tools with the normal APPDATA (the default of the tools) >> "%OUT%"
set "APPDATA=%APPDATA0%"
set "FLIGHT_USERDATA="
call tools.bat python tools\city_slots.py slots >> "%OUT%" 2>&1
type "%OUT%"
cd /d C:\
powershell -NoProfile -ExecutionPolicy Bypass -Command "Copy-Item -Force '%OUT%' 'Microsoft.PowerShell.Core\FileSystem::%SHARE%\results\go2-%STAMP%.txt'"
if errorlevel 1 echo COPY TO THE SHARE FAILED: copy %OUT% by hand
echo.
echo Done.
endlocal
