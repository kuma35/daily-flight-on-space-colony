@echo off
rem Unpack edit-tools.zip and prepare the result folder. ASCII only (cmd.exe may read this file as CP932).
rem Run a LOCAL copy (cmd.exe cannot start in a UNC folder such as \\tsclient\xfer):
rem   New-Item -ItemType Directory -Force C:\dfsc_work | Out-Null
rem   Copy-Item "\\tsclient\xfer\win-tools-kit\setup-tools.bat" "C:\dfsc_work\setup-tools.bat" ; C:\dfsc_work\setup-tools.bat
rem (A normal user cannot make FILES directly under C:\ ; folders are fine. So the zip is kept in C:\dfsc_work.)
rem Result: C:\dfsc_tools\daily-flight-tools (tools), C:\dfsc_tools_results\<yyyyMMdd-HHmm> (result folder = R)
setlocal
cd /d C:\
echo [1] looking for edit-tools.zip
set "SRC=%~dp0edit-tools.zip"
if not exist "%SRC%" set "SRC=\\tsclient\xfer\win-tools-kit\edit-tools.zip"
if not exist "%SRC%" (
  echo FAILED [1]: edit-tools.zip not found: %SRC%
  exit /b 1
)
echo     found: %SRC%
echo [2] making a time stamp
for /f %%t in ('powershell -NoProfile -Command "Get-Date -Format yyyyMMdd-HHmm"') do set "STAMP=%%t"
if "%STAMP%"=="" (
  echo FAILED [2]: could not get the date from powershell
  exit /b 1
)
set "R=C:\dfsc_tools_results\%STAMP%"
echo [3] checking C:\dfsc_tools
if exist "C:\dfsc_tools" (
  echo     C:\dfsc_tools exists. Renaming to dfsc_tools_old_%STAMP%
  ren "C:\dfsc_tools" "dfsc_tools_old_%STAMP%"
  if errorlevel 1 (
    echo FAILED [3]: cannot rename C:\dfsc_tools. Close every window whose current folder is inside it, then run again.
    exit /b 1
  )
)
echo [4] copying the zip to C:\dfsc_work\edit-tools.zip
if not exist "C:\dfsc_work" mkdir "C:\dfsc_work"
if /i "%SRC%"=="C:\dfsc_work\edit-tools.zip" (
  echo     already there, no copy needed
) else (
  copy /y "%SRC%" "C:\dfsc_work\edit-tools.zip" >nul
)
if errorlevel 1 (
  echo FAILED [4]: cannot copy the zip to C:\dfsc_work\edit-tools.zip
  exit /b 1
)
echo [5] expanding to C:\dfsc_tools
rem tar.exe (bsdtar) ships with Windows 10 or later and reads zip. Expand-Archive can fail to load its module when started from PowerShell 7.
mkdir "C:\dfsc_tools"
tar -xf "C:\dfsc_work\edit-tools.zip" -C "C:\dfsc_tools"
if errorlevel 1 (
  echo FAILED [5]: tar -xf
  exit /b 1
)
echo [6] making the result folder
mkdir "%R%"
if errorlevel 1 (
  echo FAILED [6]: cannot make %R%
  exit /b 1
)
>"C:\dfsc_tools_results\last.txt" echo %R%
echo.
echo Done.
echo   tools  : C:\dfsc_tools\daily-flight-tools
echo   result : %R%   (also written to C:\dfsc_tools_results\last.txt)
echo.
if /i "%~1"=="/nocmd" goto :end
rem Who started this bat? (PowerShell: no new window needed. Others, e.g. double-click or cmd: open a prompt in the tools folder.)
set "LAUNCHER="
for /f "delims=" %%n in ('powershell -NoProfile -EncodedCommand JABwACAAPQAgAEcAZQB0AC0AQwBpAG0ASQBuAHMAdABhAG4AYwBlACAAVwBpAG4AMwAyAF8AUAByAG8AYwBlAHMAcwAKACQAbQBlACAAPQAgACQAcAAgAHwAIABXAGgAZQByAGUALQBPAGIAagBlAGMAdAAgAHsAIAAkAF8ALgBQAHIAbwBjAGUAcwBzAEkAZAAgAC0AZQBxACAAJABQAEkARAAgAH0ACgAkAGMAIAA9ACAAJABwACAAfAAgAFcAaABlAHIAZQAtAE8AYgBqAGUAYwB0ACAAewAgACQAXwAuAFAAcgBvAGMAZQBzAHMASQBkACAALQBlAHEAIAAkAG0AZQAuAFAAYQByAGUAbgB0AFAAcgBvAGMAZQBzAHMASQBkACAAfQAKACQAbAAgAD0AIAAkAHAAIAB8ACAAVwBoAGUAcgBlAC0ATwBiAGoAZQBjAHQAIAB7ACAAJABfAC4AUAByAG8AYwBlAHMAcwBJAGQAIAAtAGUAcQAgACQAYwAuAFAAYQByAGUAbgB0AFAAcgBvAGMAZQBzAHMASQBkACAAfQAKACQAbAAuAE4AYQBtAGUACgA=') do set "LAUNCHER=%%n"
echo   started from: %LAUNCHER%
rem The name may come with extra text (e.g. "powershell.exe -encodedCommand ..."), so look for the words.
echo %LAUNCHER%| findstr /i /c:"powershell" /c:"pwsh" >nul && goto :ps
echo A new command prompt opens in the tools folder. Environment variable R is set to the result folder.
cd /d "C:\dfsc_tools\daily-flight-tools"
endlocal & set "R=%R%" & cmd /k
exit /b 0
:ps
echo Next, in this PowerShell window, run these two lines:
echo   cd C:\dfsc_tools\daily-flight-tools
echo   $R = Get-Content C:\dfsc_tools_results\last.txt
endlocal
exit /b 0
:end
endlocal
exit /b 0
