@echo off
setlocal enabledelayedexpansion
chcp 65001 >nul 2>&1
title Actualizar llama.cpp (upstream) preservando custom_ui
color 0B

set "CUSTOM_DIR=%~dp0"
if "%CUSTOM_DIR:~-1%"=="\" set "CUSTOM_DIR=%CUSTOM_DIR:~0,-1%"
for %%I in ("%CUSTOM_DIR%\..") do set "REPO_DIR=%%~fI"
cd /d "%REPO_DIR%"

set "BK=%REPO_DIR%\_custom_backup"
if exist "%BK%" rmdir /s /q "%BK%"
mkdir "%BK%" >nul 2>&1

echo.
echo  ==========================================================
echo   ACTUALIZACION MODULAR DE LLAMA.CPP (UPSTREAM)
echo   Preserva toda la carpeta custom_ui
echo  ==========================================================
echo.

echo [1/4] Respaldando carpeta custom_ui en _custom_backup...
xcopy "%CUSTOM_DIR%\*" "%BK%\" /E /Y /Q >nul

echo [2/4] Descargando ultimos cambios de upstream (ggml-org/llama.cpp)...
git fetch upstream
if errorlevel 1 (
    echo [ERROR] Fallo git fetch upstream. Revisa conexion o remoto.
    pause
    exit /b 1
)

echo [3/4] Fusionando upstream/master...
git checkout -- custom_ui >nul 2>&1
git merge -X theirs upstream/master --no-edit
if errorlevel 1 (
    echo [AVISO] Hubo conflictos en archivos de upstream. Resuelvelos o ejecuta: git merge --abort
    pause
    exit /b 1
)

echo [4/4] Restaurando carpeta custom_ui...
xcopy "%BK%\*" "%CUSTOM_DIR%\" /E /Y /Q >nul
rmdir /s /q "%BK%" >nul 2>&1

echo.
echo  [OK] llama.cpp actualizado sin tocar custom_ui.
echo  Si quieres recompilar ahora para RTX 5080, ejecuta custom_ui\compilar_para_5080.bat.
echo.
pause
