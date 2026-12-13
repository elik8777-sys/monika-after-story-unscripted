@echo off
set "ROOT_DIR=%~dp0"
if "%ROOT_DIR:~-1%"=="\" set "ROOT_DIR=%ROOT_DIR:~0,-1%"
set "GAME_DIR=%ROOT_DIR%\game"
set "PS1=%GAME_DIR%\Submods\AI_Chat\Monika_Vision.ps1"
if not exist "%PS1%" (
    echo [ERROR] Could not find %PS1%
    pause
    exit /b 1
)
start "" /B powershell.exe -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -STA -File "%PS1%" -GameDir "%GAME_DIR%"
