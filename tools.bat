@echo off
rem Python environment (.venv) for tools\ (adding / editing terrain). ASCII only (cmd.exe may read this file as CP932).
rem   tools.bat                                     open a cmd window with .venv active (exit to leave)
rem   tools.bat python tools\city.py plan osaka     run one command in .venv
rem To edit the terrain of an unzipped play folder, set FLIGHT_PLAY to it (the tools then use its userdata\):
rem   PowerShell:  $env:FLIGHT_PLAY = "C:\work\daily-flight-play-full-YYYYMMDD-NN"      cmd:  set FLIGHT_PLAY=C:\work\daily-flight-play-full-YYYYMMDD-NN
rem Creates .venv and installs requirements.txt on the first run, and again when requirements.txt changes.
setlocal
set "HERE=%~dp0"
if not exist "%HERE%.venv\Scripts\python.exe" (
  echo [tools.bat] creating .venv
  where py >nul 2>nul && (py -3 -m venv "%HERE%.venv") || (python -m venv "%HERE%.venv")
  if not exist "%HERE%.venv\Scripts\python.exe" (
    echo Python 3 was not found. Install Python 3.12 from https://www.python.org/ and try again.
    exit /b 1
  )
)
set "NOW="
for /f "skip=1 tokens=*" %%h in ('certutil -hashfile "%HERE%requirements.txt" SHA256') do if not defined NOW set "NOW=%%h"
set "OLD="
if exist "%HERE%.venv\.requirements.sha256" set /p OLD=<"%HERE%.venv\.requirements.sha256"
if not "%NOW%"=="%OLD%" (
  echo [tools.bat] installing libraries: numpy, scipy, Pillow
  "%HERE%.venv\Scripts\python.exe" -m pip install -r "%HERE%requirements.txt" || exit /b 1
  >"%HERE%.venv\.requirements.sha256" echo %NOW%
)
call "%HERE%.venv\Scripts\activate.bat"
cd /d "%HERE%"
if "%~1"=="" (
  echo [tools.bat] .venv is active in this window. Type exit to leave.
  cmd /k
  exit /b 0
)
%*
exit /b %errorlevel%
