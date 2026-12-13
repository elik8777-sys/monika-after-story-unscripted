@echo off
chcp 65001 >nul
title Install Local AI Model (Monika AI Chat v7.6.3)
echo ==========================================================
echo   Monika AI Chat — Local LLM Installer (Ollama)
echo ==========================================================
echo.
echo   Choose a model for your PC hardware:
echo.
echo   [1] BEST QUALITY — qwen2.5:7b (~4.7 GB)
echo       Recommended: 8 GB+ VRAM GPU or 16 GB+ RAM
echo.
echo   [2] FAST / LAPTOP — qwen2.5:3b (~1.9 GB)
echo       Great for 4 GB VRAM GPU or 8 GB RAM laptops
echo.
echo   [3] ULTRA-LIGHT / OLD PC — qwen2.5:1.5b (~1.0 GB)
echo       Runs even on older CPU-only laptops (4-8 GB RAM, no GPU)
echo.
set "M_CHOICE=1"
set /p "M_CHOICE=Choose 1, 2, or 3 and press Enter [default 1]: "
set "CHAT_MODEL=qwen2.5:7b"
if "%M_CHOICE%"=="2" set "CHAT_MODEL=qwen2.5:3b"
if "%M_CHOICE%"=="3" set "CHAT_MODEL=qwen2.5:1.5b"

set "OLLAMA_CMD="
where ollama >nul 2>&1
if %errorlevel%==0 set "OLLAMA_CMD=ollama"
if "%OLLAMA_CMD%"=="" if exist "%LOCALAPPDATA%\Programs\Ollama\ollama.exe" set "OLLAMA_CMD=%LOCALAPPDATA%\Programs\Ollama\ollama.exe"
if "%OLLAMA_CMD%"=="" if exist "%ProgramFiles%\Ollama\ollama.exe" set "OLLAMA_CMD=%ProgramFiles%\Ollama\ollama.exe"
if "%OLLAMA_CMD%"=="" goto :no_ollama

echo.
echo [OK] Ollama found. Checking service...
"%OLLAMA_CMD%" list >nul 2>&1
if %errorlevel%==0 goto :ready
if exist "%LOCALAPPDATA%\Programs\Ollama\ollama app.exe" start "" "%LOCALAPPDATA%\Programs\Ollama\ollama app.exe"
if not exist "%LOCALAPPDATA%\Programs\Ollama\ollama app.exe" start "" /MIN "%OLLAMA_CMD%" serve
for /L %%i in (1,1,6) do (
    timeout /t 2 /nobreak >nul
    "%OLLAMA_CMD%" list >nul 2>&1 && goto :ready
)
:ready
echo Pulling %CHAT_MODEL% (supports EN / ES / PT / FR / IT / DE / RU)...
echo.
"%OLLAMA_CMD%" pull %CHAT_MODEL%
if not %errorlevel%==0 goto :fail
echo.
echo [DONE] %CHAT_MODEL% is ready! Launch Monika After Story or Launch_Monika_Companion.bat.
pause
exit /b 0
:no_ollama
echo [!] Ollama not found. Download it first from https://ollama.com/download
pause
exit /b 1
:fail
echo [!] Download failed. Check your internet connection and try again.
pause
exit /b 1
