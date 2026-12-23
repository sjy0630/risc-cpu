@echo off
setlocal
pushd "%~dp0"
set "PYTHONPATH=%CD%\build\host;%PYTHONPATH%"
set "PORT=%~1"
if not defined PORT set "PORT=auto"
if /i "%~2"=="download" (
    python scripts\download.py --port "%PORT%" build\system\tinyos.elf
) else (
    echo Connect to running TinyOS. Press Enter for a prompt, Ctrl+] to exit.
    echo If the board prints READY, exit and run uart.cmd %PORT% download
    python scripts\download.py --port "%PORT%" --attach
)
set "RC=%ERRORLEVEL%"
popd
if not "%RC%"=="0" pause
exit /b %RC%
