@echo off
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0rot.ps1" diag
echo.
echo done. log saved on the USB stick (rot-*.txt)
pause
