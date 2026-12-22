@echo off
rem One command for the real-PC checks. ASCII only.
rem   PowerShell:  & "Microsoft.PowerShell.Core\FileSystem::\\tsclient\xfer\win-tools-kit\go.bat"
rem   add "fresh" to unpack the tools again (the old C:\dfsc_tools is renamed, never deleted).
setlocal
set "KIT=%~dp0"
rem If this bat was copied elsewhere (no kit files next to it), use the share.
if not exist "%KIT%check-tools.ps1" set "KIT=\\tsclient\xfer\win-tools-kit\"
set "KITD=%KIT:~0,-1%"
cd /d C:\
if not exist "C:\dfsc_work" mkdir "C:\dfsc_work"
echo [go 1] copying the kit files to C:\dfsc_work
powershell -NoProfile -ExecutionPolicy Bypass -Command "Copy-Item -Force ('Microsoft.PowerShell.Core\FileSystem::' + '%KIT%' + '*') 'C:\dfsc_work\'"
if errorlevel 1 (
  echo FAILED [go 1]: cannot copy from %KIT%
  exit /b 1
)
if not exist "C:\dfsc_work\check-tools.ps1" (
  echo FAILED [go 1]: check-tools.ps1 was not copied from %KIT%
  exit /b 1
)
set "NEED=0"
if /i "%~1"=="fresh" set "NEED=1"
if not exist "C:\dfsc_tools\daily-flight-tools\tools.bat" set "NEED=1"
if "%NEED%"=="1" (
  echo [go 2] unpacking the tools
  call C:\dfsc_work\setup-tools.bat /nocmd
  if errorlevel 1 exit /b 1
) else (
  echo [go 2] the tools are already unpacked ^(use "go.bat fresh" to unpack again^)
)
echo [go 3] running the checks
powershell -NoProfile -ExecutionPolicy Bypass -File "C:\dfsc_work\check-tools.ps1" -Kit "%KITD%"
echo.
echo All done. Results: C:\dfsc_tools_results\ and the share's results folder.
endlocal
