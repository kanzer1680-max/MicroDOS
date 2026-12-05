@echo off
rem ============================================================
rem build.bat : build MicroDOS on Windows using NASM only
rem
rem   build.bat           build build\os.img
rem   build.bat run       build, then start QEMU if installed
rem   build.bat clean     delete the build folder
rem
rem If NASM is not found automatically, set its full path first:
rem   set NASM_EXE=C:\Program Files\NASM\nasm.exe
rem ============================================================
setlocal

rem Always run from the folder that contains this file
cd /d "%~dp0"

if /i "%~1"=="clean" goto :clean

call :find_nasm
if errorlevel 1 goto :no_nasm

if not exist build mkdir build

echo [0/3] Converting asset\cursor.png...
python tools\png2raw.py asset\cursor.png build\cursor.raw 32 32
if errorlevel 1 goto :error

echo [1/3] Assembling bootloader...
"%NASM%" -f bin boot\boot.asm -o build\boot.bin
if errorlevel 1 goto :error

echo [2/3] Assembling kernel...
"%NASM%" -f bin src\kernel.asm -o build\kernel.bin
if errorlevel 1 goto :error

echo [3/3] Creating floppy image...
powershell -NoProfile -ExecutionPolicy Bypass -File tools\make_img.ps1
if errorlevel 1 goto :error

echo.
echo BUILD OK: build\os.img
echo You can use this file as a floppy image in VMware.

if /i "%~1"=="run" goto :run
goto :eof

:find_nasm
rem 1) user-provided path wins
if defined NASM_EXE set "NASM=%NASM_EXE%" & exit /b 0
rem 2) nasm already on PATH
where nasm >nul 2>nul
if not errorlevel 1 set "NASM=nasm" & exit /b 0
rem 3) common install locations
if exist "%ProgramFiles%\NASM\nasm.exe" set "NASM=%ProgramFiles%\NASM\nasm.exe" & exit /b 0
if exist "%ProgramFiles(x86)%\NASM\nasm.exe" set "NASM=%ProgramFiles(x86)%\NASM\nasm.exe" & exit /b 0
if exist "%LOCALAPPDATA%\bin\NASM\nasm.exe" set "NASM=%LOCALAPPDATA%\bin\NASM\nasm.exe" & exit /b 0
if exist "%LOCALAPPDATA%\Microsoft\WinGet\Links\nasm.exe" set "NASM=%LOCALAPPDATA%\Microsoft\WinGet\Links\nasm.exe" & exit /b 0
exit /b 1

:no_nasm
echo.
echo ERROR: nasm.exe was not found.
echo Find it with:   dir /s /b "C:\nasm.exe"
echo Then run:       set NASM_EXE=the full path to nasm.exe
echo and run build.bat again in the same window.
exit /b 1

:run
where qemu-system-i386 >nul 2>nul
if errorlevel 1 (
    echo.
    echo qemu-system-i386 not found in PATH, skipping run.
    goto :eof
)
qemu-system-i386 -fda build\os.img
goto :eof

:clean
if exist build rmdir /s /q build
echo Deleted build folder.
goto :eof

:error
echo.
echo BUILD FAILED. See the error above.
exit /b 1
