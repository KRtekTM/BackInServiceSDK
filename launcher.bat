@echo off
cd /d "%~dp0"
set "BIS_SDK_ROOT=%~dp0"
set "PYTHONPATH=%~dp0src"
python -m bis_telemetry launcher
if errorlevel 1 pause
