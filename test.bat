@echo off
rem Runs the unit tests, as test.sh does. They share one global core environment, so they
rem run on one thread. No window or sound card is needed, but the test program links SDL2,
rem so SDL2.dll (from the Odin install) must sit next to it or Windows refuses to start it
rem (exit code -1073741515, DLL not found).
rem Do not name a variable ODIN_ROOT here: the Odin compiler reads that variable itself and
rem rejects the value with the trailing backslash that `odin root` prints.
setlocal
cd /d "%~dp0"

for /f "delims=" %%r in ('odin root') do set "SDL2_DLL=%%r\vendor\sdl2\SDL2.dll"
echo SDL2.dll: %SDL2_DLL%
if not exist "%SDL2_DLL%" exit /b 1
if not exist build mkdir build
copy /y "%SDL2_DLL%" build\ >nul
if errorlevel 1 exit /b 1

odin test src -vet-unused-imports -define:ODIN_TEST_THREADS=1 -out:build\gen26_test.exe
if errorlevel 1 exit /b 1
