@echo off
chcp 65001 >nul
title Install Local Vision Model (Monika Eyes v7.6.3)
echo ==========================================================
echo   Monika Eyes — Local Vision Model Installer
echo ==========================================================
echo.
echo   [1] SMART EYES — qwen2.5vl:7b (~6.0 GB)
echo       Best accuracy for characters, memes, text & screen context (8GB+ VRAM or 16GB+ RAM)
echo.
echo   [2] FAST EYES  — qwen2.5vl:3b (~3.2 GB)
echo       Lighter and faster for 6GB VRAM GPUs
echo.
set "V_CHOICE=1"
set /p "V_CHOICE=Choose 1 or 2 and press Enter [default 1]: "
set "V_MODEL=qwen2.5vl:7b"
if "%V_CHOICE%"=="2" set "V_MODEL=qwen2.5vl:3b"

set "OLLAMA_CMD="
where ollama >nul 2>&1
if %errorlevel%==0 set "OLLAMA_CMD=ollama"
if "%OLLAMA_CMD%"=="" if exist "%LOCALAPPDATA%\Programs\Ollama\ollama.exe" set "OLLAMA_CMD=%LOCALAPPDATA%\Programs\Ollama\ollama.exe"
if "%OLLAMA_CMD%"=="" if exist "%ProgramFiles%\Ollama\ollama.exe" set "OLLAMA_CMD=%ProgramFiles%\Ollama\ollama.exe"
if "%OLLAMA_CMD%"=="" goto :no_ollama

"%OLLAMA_CMD%" list >nul 2>&1
if %errorlevel%==0 goto :v_ready
if exist "%LOCALAPPDATA%\Programs\Ollama\ollama app.exe" start "" "%LOCALAPPDATA%\Programs\Ollama\ollama app.exe"
if not exist "%LOCALAPPDATA%\Programs\Ollama\ollama app.exe" start "" /MIN "%OLLAMA_CMD%" serve
for /L %%i in (1,1,6) do (
    timeout /t 2 /nobreak >nul
    "%OLLAMA_CMD%" list >nul 2>&1 && goto :v_ready
)
:v_ready
echo Pulling %V_MODEL%...
"%OLLAMA_CMD%" pull %V_MODEL%
if not %errorlevel%==0 goto :fail
echo.
echo [DONE] %V_MODEL% installed! Launch Monika Eyes or Companion.
pause
exit /b 0
:no_ollama
echo [!] Ollama not found. Download it from https://ollama.com/download
pause
exit /b 1
:fail
echo [!] Download failed. Check your connection and try again.
pause
exit /b 1
