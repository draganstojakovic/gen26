@echo off
rem Packs a Windows release, dist\gen26-<version>-windows-x64.zip: one folder holding gen26.exe,
rem SDL2.dll (from the Odin install), the libretro core (cores\, fetched by
rem tools\fetch_core.py), the README and VERSION.
setlocal
cd /d "%~dp0"

set "VERSION="
set /p VERSION=<VERSION
if not defined VERSION (
    echo Could not read VERSION
    exit /b 1
)
set "NAME=gen26-%VERSION%-windows-x64"
set "STAGE=dist\%NAME%"
if not exist cores\genesis_plus_gx_libretro.dll (
    echo cores\genesis_plus_gx_libretro.dll is missing: run tools\fetch_core.py --platform windows
    exit /b 1
)

if not exist build mkdir build
odin build src -o:speed -no-bounds-check -disable-assert -no-type-assert -out:build\gen26.exe
if errorlevel 1 exit /b 1

for /f "delims=" %%r in ('odin root') do set "ODIN_ROOT=%%r"
if not exist "%ODIN_ROOT%\vendor\sdl2\SDL2.dll" (
    echo SDL2.dll not found in the Odin install: %ODIN_ROOT%\vendor\sdl2
    exit /b 1
)

if exist "%STAGE%" rmdir /s /q "%STAGE%"
if exist "dist\%NAME%.zip" del "dist\%NAME%.zip"
mkdir "%STAGE%\cores"
if errorlevel 1 exit /b 1
copy /y build\gen26.exe "%STAGE%\" >nul
if errorlevel 1 exit /b 1
copy /y "%ODIN_ROOT%\vendor\sdl2\SDL2.dll" "%STAGE%\" >nul
if errorlevel 1 exit /b 1
copy /y cores\genesis_plus_gx_libretro.dll "%STAGE%\cores\" >nul
if errorlevel 1 exit /b 1
copy /y README.md "%STAGE%\" >nul
if errorlevel 1 exit /b 1
copy /y VERSION "%STAGE%\" >nul
if errorlevel 1 exit /b 1
copy /y LICENSE "%STAGE%\" >nul
if errorlevel 1 exit /b 1
copy /y THIRD_PARTY.md "%STAGE%\" >nul
if errorlevel 1 exit /b 1
xcopy /e /i /y third_party "%STAGE%\third_party" >nul
if errorlevel 1 exit /b 1

rem Windows' own tar writes zip files; the GNU tar that comes with Git can't, so name it in full.
"%SystemRoot%\System32\tar.exe" -a -c -f "dist\%NAME%.zip" -C dist "%NAME%"
if errorlevel 1 exit /b 1
echo Packed dist\%NAME%.zip
