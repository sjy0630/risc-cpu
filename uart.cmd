@echo off
setlocal EnableExtensions DisableDelayedExpansion
set "APP_FILE=%~f3"
set "APP_MODE="
if /i "%~3"=="--full" (
    set "APP_FILE=%~f4"
    set "APP_MODE=--full"
)
pushd "%~dp0" || exit /b 1
set "PYTHONPATH=%CD%\build\host;%PYTHONPATH%"
set "PORT=%~1"
if not defined PORT set "PORT=auto"
set "MODE=%~2"
if not defined MODE set "MODE=attach"

rem cmd.exe does not inherit PowerShell aliases. Validate the interpreter and
rem pySerial before opening the port. Never invoke the Windows Store shim.
set "PY="
if defined CONDA_PREFIX call :probe "%CONDA_PREFIX%\python.exe"
if not defined PY call :probe "%SystemRoot%\py.exe" -3
if not defined PY for /f "delims=" %%I in ('%SystemRoot%\System32\where.exe $PATH:py.exe 2^>nul') do call :probe "%%I" -3
if not defined PY for /f "delims=" %%I in ('%SystemRoot%\System32\where.exe $PATH:python.exe 2^>nul') do call :probe "%%I"
if not defined PY (
    echo Python 3.9+ with pySerial is required. From the project root, try:
    echo py -3 -m pip install --target .\build\host pyserial==3.5
    set "RC=1"
    goto finish
)

if /i "%MODE%"=="check" (
    echo Port: "%PORT%" ^(not opened^)
    "%PY%" %PY_OPT% -B -c "import sys, serial; print('Python:', sys.executable); print('pySerial:', serial.__file__)"
) else if /i "%MODE%"=="download" (
    "%PY%" %PY_OPT% scripts\download.py --port "%PORT%" build\system\tinyos.elf
) else if /i "%MODE%"=="rider" (
    "%PY%" %PY_OPT% scripts\download.py --port "%PORT%" build\rider\rider.elf
) else if /i "%MODE%"=="load" (
    if not defined APP_FILE (
        echo Usage: uart.cmd COM12 load [--full] path\to\example.c or path\to\example.app
        set "RC=2"
        goto finish
    )
    "%PY%" %PY_OPT% scripts\download.py --port "%PORT%" --load "%APP_FILE%" %APP_MODE%
) else if /i "%MODE%"=="attach" (
    echo TinyOS: press Enter. Type exit at tinyos ^> to disconnect. Rider: press ? for status.
    echo Type ls for programs, ls -l for status, load [--full] ^<path^> to upload, or unload NAME.
    echo At READY, disconnect and run uart.cmd %PORT% download for TinyOS or uart.cmd %PORT% rider for Rider.
    "%PY%" %PY_OPT% scripts\download.py --port "%PORT%" --attach
) else (
    echo Usage: uart.cmd [port] [attach^|download^|rider^|check^|load [--full] FILE]
    set "RC=2"
    goto finish
)
set "RC=%ERRORLEVEL%"
:finish
popd
if /i not "%MODE%"=="check" if /i not "%MODE%"=="load" if not "%RC%"=="0" pause
exit /b %RC%

:probe
if defined PY exit /b 0
if not exist "%~1" exit /b 1
set "CANDIDATE=%~f1"
if /i not "%CANDIDATE:\WindowsApps\=%"=="%CANDIDATE%" exit /b 1
"%CANDIDATE%" %~2 -B -c "import sys; from serial import Serial; from serial.tools.miniterm import Miniterm; sys.exit(sys.version_info < (3, 9))" >nul 2>&1
if not "%ERRORLEVEL%"=="0" exit /b 1
set "PY=%CANDIDATE%"
set "PY_OPT=%~2"
exit /b 0
