@echo off
rem go1.bat: find out why "use" was not stopped while Godot was running (item 4). ASCII only.
rem   PowerShell:  & "Microsoft.PowerShell.Core\FileSystem::\\tsclient\xfer\win-tools-kit\go1.bat"
rem Result file: C:\dfsc_tools_results\go1-<stamp>.txt, also copied to the share (results\go1-<stamp>.txt)
setlocal
set "KIT=%~dp0"
if not exist "%KIT%go1.bat" set "KIT=\\tsclient\xfer\win-tools-kit\"
set "KITD=%KIT:~0,-1%"
for %%p in ("%KITD%\..") do set "SHARE=%%~fp"
cd /d C:\
if not exist "C:\dfsc_tools\daily-flight-tools\tools.bat" (
  echo The tools are not unpacked. Run go.bat first.
  exit /b 1
)
for /f %%t in ('powershell -NoProfile -Command "Get-Date -Format yyyyMMdd-HHmm"') do set "STAMP=%%t"
if not exist "C:\dfsc_tools_results" mkdir "C:\dfsc_tools_results"
if not exist "C:\dfsc_work" mkdir "C:\dfsc_work"
set "OUT=C:\dfsc_tools_results\go1-%STAMP%.txt"
>"C:\dfsc_work\gr.py" echo import sys
>>"C:\dfsc_work\gr.py" echo sys.path.insert(0, "tools")
>>"C:\dfsc_work\gr.py" echo import city_slots
>>"C:\dfsc_work\gr.py" echo print("godot_running() =", city_slots.godot_running())
echo Start Godot now (the game or the editor) and leave it running.
pause
echo === processes whose name contains godot (tasklist) ===> "%OUT%"
tasklist /FO CSV /NH | findstr /i godot >> "%OUT%"
echo === end of the list. Nothing above = no Godot process ===>> "%OUT%"
set "FLIGHT_USERDATA=C:\dfsc_work\ud"
cd /d "C:\dfsc_tools\daily-flight-tools"
echo === city_slots.py use t1 (a Godot-running error is expected) ===>> "%OUT%"
call tools.bat python tools\city_slots.py use t1 >> "%OUT%" 2>&1
echo exit code: %errorlevel% >> "%OUT%"
echo === godot_running() as the tool sees it ===>> "%OUT%"
call tools.bat python C:\dfsc_work\gr.py >> "%OUT%" 2>&1
type "%OUT%"
cd /d C:\
powershell -NoProfile -ExecutionPolicy Bypass -Command "Copy-Item -Force '%OUT%' 'Microsoft.PowerShell.Core\FileSystem::%SHARE%\results\go1-%STAMP%.txt'"
if errorlevel 1 echo COPY TO THE SHARE FAILED: copy %OUT% by hand
echo.
echo Done. Close Godot now.
endlocal
