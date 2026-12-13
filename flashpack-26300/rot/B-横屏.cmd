@echo off
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0rot.ps1" land
echo.
echo done. log saved on the USB stick (rot-*.txt)
pause
