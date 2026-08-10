@echo off
cd /d "%~dp0"
echo ================================================
echo   Starting stock analyzer server...
echo   The browser will open automatically once ready.
echo   This window will watch the server and auto-restart it if it
echo   ever stops unexpectedly. Close the server's own window (or
echo   this one) to stop everything.
echo ================================================

start "" powershell -NoExit -ExecutionPolicy Bypass -File "%~dp0server.ps1"

set count=0
:waitloop
set /a count+=1
powershell -NoProfile -Command "try { (New-Object Net.Sockets.TcpClient).Connect('localhost',3477); exit 0 } catch { exit 1 }" >nul 2>&1
if not errorlevel 1 goto ready
if %count% GEQ 30 (
    echo Server did not become ready within 30 seconds.
    echo Check the server window for an error message.
    pause
    goto end
)
timeout /t 1 /nobreak >nul
goto waitloop

:ready
rem Port may have opened only briefly (flapping); re-check once more before opening the browser.
timeout /t 1 /nobreak >nul
powershell -NoProfile -Command "try { (New-Object Net.Sockets.TcpClient).Connect('localhost',3477); exit 0 } catch { exit 1 }" >nul 2>&1
if errorlevel 1 goto waitloop
start "" http://localhost:3477

echo.
echo Server is up. Watching it in the background (checks every 15s).
echo You can close this window without stopping the server.

:watch
timeout /t 15 /nobreak >nul
powershell -NoProfile -Command "try { (New-Object Net.Sockets.TcpClient).Connect('localhost',3477); exit 0 } catch { exit 1 }" >nul 2>&1
if errorlevel 1 (
    echo [%date% %time%] Server not responding - restarting it.
    start "" powershell -NoExit -ExecutionPolicy Bypass -File "%~dp0server.ps1"
    timeout /t 5 /nobreak >nul
)
goto watch

:end
