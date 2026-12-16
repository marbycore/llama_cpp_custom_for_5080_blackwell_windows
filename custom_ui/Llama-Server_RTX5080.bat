@echo off
setlocal enabledelayedexpansion
chcp 65001 >nul 2>&1
title Llama.cpp Launcher - RTX 5080 Blackwell
color 0B

:: Sin auto-elevacion UAC: el server corre sin admin (relojes GPU opcionales, como el launcher Linux).
:: Si queres fijar relojes GPU (3090 MHz), ejecuta el bat como Administrador manualmente.
set "CUSTOM_DIR=%~dp0"
if "%CUSTOM_DIR:~-1%"=="\" set "CUSTOM_DIR=%CUSTOM_DIR:~0,-1%"
for %%I in ("%CUSTOM_DIR%\..") do set "LLAMA_DIR=%%~fI"
cd /d "%LLAMA_DIR%"
set "RESULT_FILE=%CUSTOM_DIR%\llama_launch.txt"
set "REAL_PORT=5050"
set "DISC_PORT=11434"
set "DBGLOG=%CUSTOM_DIR%\bat_debug.log"
echo [%date% %time%] bat iniciado, CUSTOM_DIR=%CUSTOM_DIR%, LLAMA_DIR=%LLAMA_DIR%, CWD=%CD% >> "%DBGLOG%"

:START
cls
:: Kill stale llama-server processes (zombies hold VRAM and block port 5050)
taskkill /f /im llama-server.exe >nul 2>&1
ping -n 3 127.0.0.1 >nul
:: Limpieza de procesos auxiliares
taskkill /f /im node.exe >nul 2>&1
taskkill /f /im dns-sd.exe >nul 2>&1

echo.
echo  ╔══════════════════════════════════════════════════════════╗
echo  #  Llama.cpp Custom Launcher - RTX 5080 (Blackwell)        #
echo  ╚══════════════════════════════════════════════════════════╝
echo.

for /f "usebackq delims=" %%M in (`powershell -NoProfile -ExecutionPolicy Bypass -File "%CUSTOM_DIR%\launch_state_query.ps1" -Query mode`) do set "LAUNCH_MODE=%%M"
echo [%date% %time%] paso1 mode=!LAUNCH_MODE! >> "%DBGLOG%"

if /I "!LAUNCH_MODE!"=="headless" (
    echo  [Headless] Pre-generated config detected - GUI skipped.
) else (
    powershell -NoProfile -ExecutionPolicy Bypass -File "%CUSTOM_DIR%\launcher_gui.ps1"
)
echo [%date% %time%] paso2 gui terminada >> "%DBGLOG%"

if not exist "%CUSTOM_DIR%\launch_state.json" (
    echo  ❌ Operation cancelled.
    ping -n 3 127.0.0.1 >nul
    exit /b
)
echo [%date% %time%] paso3 launch_state existe >> "%DBGLOG%"

:: Leer resultados
for /f "usebackq tokens=1-23 delims=|" %%A in (`powershell -NoProfile -ExecutionPolicy Bypass -File "%CUSTOM_DIR%\launch_state_query.ps1" -Query config`) do (
    set "MODEL_PATH=%%A"
    set "VAL_CTX=%%B"
    set "VAL_NGL=%%C"
    set "VAL_NP=%%D"
    set "VAL_BATCH=%%E"
    set "HERMES_CFG=%%F"
    set "VAL_LAN=%%G"
    set "VAL_TAVILY=%%H"
    set "VAL_KV=%%I"
    set "VAL_KVD=%%J"
    set "VAL_MTP=%%K"
    set "VAL_DRAFTMAX=%%L"
    set "VAL_DRAFTPMIN=%%M"
    set "VAL_TEMP=%%N"
    set "VAL_TOPP=%%O"
    set "VAL_TOPK=%%P"
    set "VAL_MINP=%%Q"
    set "VAL_PRESENCE=%%R"
    set "VAL_REPEAT=%%S"
    set "VAL_DFLASH=%%T"
    set "VAL_DRAFTPATH=%%U"
    set "VAL_MMPROJ=%%V"
    set "VAL_MMPROJPATH=%%W"

    :: ── Configuración por defecto para Inkling-2 (cada modelo usa su propio DSpark) ──
    :: Los valores de abajo se aplican sobre la UI si el modelo es Inkling-2:
    :: ctx=192K, ngl=99, np=1, kv=q4_0, kvD=default, mtp=0, dflash=1, dspark=1,
    :: temp=0.6, topP=0.95, topK=20, minP=0.10, ub=256, no-mmproj, fit off
    if not "!MODEL_PATH!"=="" (
        echo !MODEL_PATH! | findstr /i "Inkling" >nul
        if !errorlevel! equ 0 (
            set "VAL_CTX=196608"
            set "VAL_NGL=99"
            set "VAL_NP=1"
            set "VAL_KV=q4_0"
            set "VAL_KVD=default"
            set "VAL_TEMP=0.6"
            set "VAL_TOPP=0.95"
            set "VAL_TOPK=20"
            set "VAL_MINP=0.10"
            set "VAL_MTP=0"
            set "VAL_DFLASH=1"
            set "VAL_DSPARK=1"
            if not defined B_ARGS set "B_ARGS=-ub 256"
            for /f "delims=" %%F in ('dir /b "!MODEL_PATH!\dspark*.gguf" 2^>nul') do (
                set "SPEC_ARGS=--spec-type draft-dspark --spec-draft-n-max 3 --model-draft "!MODEL_PATH!\%%F" --spec-draft-type-k q4_0 --spec-draft-type-v q4_0"
                set "SPEC_LABEL=draft-dspark n=3"
                set "SPEC_CHOICE=dflash"
                set "VAL_DRAFTPATH=!MODEL_PATH!\%%F"
                goto :InklingDSparkFound
            )
        )
    )
)
:InklingDSparkFound
if "!VAL_DRAFTPATH!"=="none" set "VAL_DRAFTPATH="
if "!VAL_MMPROJPATH!"=="none" set "VAL_MMPROJPATH="
:: Defaults MTP (si launch_state.json no los trae, usar valores actuales)
if "!VAL_DRAFTMAX!"=="" set "VAL_DRAFTMAX=2"
if "!VAL_DRAFTPMIN!"=="" set "VAL_DRAFTPMIN=0.00"

for /f "usebackq tokens=1-10 delims=|" %%A in (`powershell -NoProfile -ExecutionPolicy Bypass -File "%CUSTOM_DIR%\launch_state_query.ps1" -Query extra`) do (
    set "VAL_THREADS=%%A"
    set "VAL_NCPU_MOE=%%B"
    set "VAL_LOAD_MODE=%%C"
    set "VAL_LAZY_MODE=%%D"
    set "VAL_OT=%%E"
    set "VAL_MOE_CACHE=%%F"
    set "VAL_REASONING=%%G"
    set "VAL_REASON_PRES=%%H"
    set "VAL_REASON_FMT=%%I"
    set "VAL_REASON_BUD=%%J"
)
if "!VAL_THREADS!"=="none" set "VAL_THREADS="
if "!VAL_NCPU_MOE!"=="none" set "VAL_NCPU_MOE="
if "!VAL_LOAD_MODE!"=="none" set "VAL_LOAD_MODE="
if "!VAL_LAZY_MODE!"=="none" set "VAL_LAZY_MODE="
if "!VAL_OT!"=="none" set "VAL_OT="
if "!VAL_MOE_CACHE!"=="none" set "VAL_MOE_CACHE="

echo [%date% %time%] paso4 config leida: MODEL=!MODEL_PATH! SPEC=dflash=!VAL_DFLASH! mtp=!VAL_MTP! mmproj=!VAL_MMPROJ! >> "%DBGLOG%"

:: Consumir config: la proxima ejecucion vuelve al flujo GUI normal
powershell -NoProfile -ExecutionPolicy Bypass -File "%CUSTOM_DIR%\launch_state_query.ps1" -Query reset >nul 2>&1
echo [%date% %time%] paso5 reset hecho >> "%DBGLOG%"

:: Shim de Ollama (solo si node existe)
where node >nul 2>&1
if errorlevel 1 (
    echo [%date% %time%] shim omitido (node no encontrado) >> "%DBGLOG%"
) else (
    start "Blackwell-Shim" /min node "!CUSTOM_DIR!\ollama_shim.js" "!VAL_TAVILY!"
    echo [%date% %time%] shim lanzado >> "%DBGLOG%"
)

:: Procesar IP y LAN
set "L_HOST=127.0.0.1"
set "L_IP=Localhost"


if "!VAL_LAN!"=="1" (
    for /f "usebackq tokens=*" %%I in (`powershell -NoProfile -Command "Get-NetIPAddress -AddressFamily IPv4 | where {$_.IPAddress -like '192.*' -or $_.IPAddress -like '10.*' -or $_.IPAddress -like '172.*'} | select -ExpandProperty IPAddress -First 1"`) do set "CURRENT_IP=%%I"
    if NOT "!CURRENT_IP!"=="" (
        set "L_HOST=0.0.0.0"
        set "L_IP=!CURRENT_IP!"
    )
)
echo [%date% %time%] paso6 LAN resuelta L_HOST=!L_HOST! >> "%DBGLOG%"

:: URLs for access (clickable in Windows Terminal)
set "URL_LOCAL=http://127.0.0.1:!REAL_PORT!/#/"
set "URL_LAN_IP=http://!L_IP!:!REAL_PORT!/#/"
set "URL_LAN_NAME=http://!COMPUTERNAME!:!REAL_PORT!/#/"
:: ESC + OSC 8: hyperlink subrayado en Windows Terminal
for /f "delims=" %%E in ('powershell -NoProfile -Command "[char]27"') do set "ESC=%%E"
set "ESCBS=!ESC!\"
echo [%date% %time%] paso7 URLs+ESC resueltos >> "%DBGLOG%"



:: Model data (name, size, creator, quantization)
for %%F in ("!MODEL_PATH!") do set "MODEL_NAME=%%~nxF"
set "LLAMA_MODEL=!MODEL_PATH!"
set "MODEL_SIZE="
for /f "usebackq delims=" %%S in (`powershell -NoProfile -Command "$b=(Get-Item -LiteralPath $env:LLAMA_MODEL).Length; '{0:N2}' -f ($b/1GB)"`) do set "MODEL_SIZE=%%S GB"
if "!MODEL_SIZE!"=="" set "MODEL_SIZE=?.?? GB"
echo [%date% %time%] paso8 MODEL_SIZE=!MODEL_SIZE! >> "%DBGLOG%"
:: Detectar creador desde el nombre del archivo
set "MODEL_CREATOR=Desconocido"
echo !MODEL_NAME! | findstr /i "_UD_\|_UD.gguf\|-UD-\|-UD.gguf" >nul && set "MODEL_CREATOR=Unsloth"
echo !MODEL_NAME! | findstr /i "unsloth" >nul && set "MODEL_CREATOR=Unsloth"
echo !MODEL_NAME! | findstr /i "bartowski" >nul && set "MODEL_CREATOR=Bartowski"
echo !MODEL_NAME! | findstr /i "lmstudio" >nul && set "MODEL_CREATOR=LM Studio"
echo !MODEL_NAME! | findstr /i "mlabonne" >nul && set "MODEL_CREATOR=mlabonne"
echo !MODEL_NAME! | findstr /i "TheBloke" >nul && set "MODEL_CREATOR=TheBloke"
echo !MODEL_NAME! | findstr /i "turboderp" >nul && set "MODEL_CREATOR=turboderp"
:: Detect quantization
set "MODEL_QUANT=N/A"
echo !MODEL_NAME! | findstr /i "IQ1_S" >nul && set "MODEL_QUANT=IQ1_S"
echo !MODEL_NAME! | findstr /i "IQ1_M" >nul && set "MODEL_QUANT=IQ1_M"
echo !MODEL_NAME! | findstr /i "IQ2_XXS" >nul && set "MODEL_QUANT=IQ2_XXS"
echo !MODEL_NAME! | findstr /i "IQ2_XS" >nul && set "MODEL_QUANT=IQ2_XS"
echo !MODEL_NAME! | findstr /i "IQ2_S" >nul && set "MODEL_QUANT=IQ2_S"
echo !MODEL_NAME! | findstr /i "IQ3_XXS" >nul && set "MODEL_QUANT=IQ3_XXS"
echo !MODEL_NAME! | findstr /i "IQ3_XS" >nul && set "MODEL_QUANT=IQ3_XS"
echo !MODEL_NAME! | findstr /i "IQ3_S" >nul && set "MODEL_QUANT=IQ3_S"
echo !MODEL_NAME! | findstr /i "IQ3_M" >nul && set "MODEL_QUANT=IQ3_M"
echo !MODEL_NAME! | findstr /i "IQ4_XS" >nul && set "MODEL_QUANT=IQ4_XS"
echo !MODEL_NAME! | findstr /i "IQ4_NL" >nul && set "MODEL_QUANT=IQ4_NL"
echo !MODEL_NAME! | findstr /i "Q2_K" >nul && set "MODEL_QUANT=Q2_K"
echo !MODEL_NAME! | findstr /i "Q3_K_S" >nul && set "MODEL_QUANT=Q3_K_S"
echo !MODEL_NAME! | findstr /i "Q3_K_M" >nul && set "MODEL_QUANT=Q3_K_M"
echo !MODEL_NAME! | findstr /i "Q3_K_L" >nul && set "MODEL_QUANT=Q3_K_L"
echo !MODEL_NAME! | findstr /i "Q4_K_S" >nul && set "MODEL_QUANT=Q4_K_S"
echo !MODEL_NAME! | findstr /i "Q4_K_M" >nul && set "MODEL_QUANT=Q4_K_M"
echo !MODEL_NAME! | findstr /i "Q4_0" >nul && set "MODEL_QUANT=Q4_0"
echo !MODEL_NAME! | findstr /i "Q5_K_S" >nul && set "MODEL_QUANT=Q5_K_S"
echo !MODEL_NAME! | findstr /i "Q5_K_M" >nul && set "MODEL_QUANT=Q5_K_M"
echo !MODEL_NAME! | findstr /i "Q6_K" >nul && set "MODEL_QUANT=Q6_K"
echo !MODEL_NAME! | findstr /i "Q8_0" >nul && set "MODEL_QUANT=Q8_0"
echo !MODEL_NAME! | findstr /i "F16" >nul && set "MODEL_QUANT=F16"
if exist "!HERMES_CFG!" (
    powershell -NoProfile -ExecutionPolicy Bypass -File "!CUSTOM_DIR!\sync_hermes.ps1" -ConfigPath "!HERMES_CFG!" -ModelName "!MODEL_NAME!" -Context "!VAL_CTX!" -EnableTavily "!VAL_TAVILY!"
)
echo [%date% %time%] paso9 sync_hermes hecho >> "%DBGLOG%"


:: Argumentos de Batch y MCP Web UI
set "B_ARGS="
if NOT "!VAL_BATCH!"=="" if /I NOT "!VAL_BATCH!"=="Default" (set "B_ARGS=-ub !VAL_BATCH!")

:: Argumentos de Threads, CPU MoE y Engram
set "THREADS_ARGS="
if NOT "!VAL_THREADS!"=="" set "THREADS_ARGS=-t !VAL_THREADS!"

set "MOE_ARGS="
if NOT "!VAL_NCPU_MOE!"=="" set "MOE_ARGS=--n-cpu-moe !VAL_NCPU_MOE!"

set "ENGRAM_ARGS="
if NOT "!VAL_LOAD_MODE!"=="" set "ENGRAM_ARGS=!ENGRAM_ARGS! --load-mode !VAL_LOAD_MODE!"
if NOT "!VAL_LAZY_MODE!"=="" set "ENGRAM_ARGS=!ENGRAM_ARGS! --lazy-mode !VAL_LAZY_MODE!"
if NOT "!VAL_OT!"=="" set "ENGRAM_ARGS=!ENGRAM_ARGS! -ot !VAL_OT!"
if NOT "!VAL_MOE_CACHE!"=="" set "ENGRAM_ARGS=!ENGRAM_ARGS! --moe-cache-mib !VAL_MOE_CACHE!"
if defined ENGRAM_ARGS set "ENGRAM_ARGS=!ENGRAM_ARGS:~1!"

:: ── MCP Tavily Web UI (navegador -> mcp.tavily.com via cors-proxy) ──
set "MCP_ARGS="
set "MCP_STATUS=Desactivado"
if defined TAVILY_API_KEY (
    echo [%date% %time%] paso10 tavily key definida, llamando setup >> "%DBGLOG%"
    powershell -NoProfile -ExecutionPolicy Bypass -File "!CUSTOM_DIR!\setup_tavily_mcp.ps1"
    echo [%date% %time%] paso11 setup_tavily termino exit=!errorlevel! >> "%DBGLOG%"
    set "MCP_EXIT=!errorlevel!"
    if "!MCP_EXIT!"=="0" (
        set "JSON_FILE=%CUSTOM_DIR%\llama_webui_config.json"
        set "MCP_ARGS=--ui-mcp-proxy --ui-config-file !JSON_FILE!"
        set "MCP_STATUS=ACTIVO - Tavily Web Search"
    ) else (
        set "MCP_STATUS=Sin TAVILY_API_KEY - Desactivado"
    )
) else (
    set "MCP_STATUS=Sin TAVILY_API_KEY - Desactivado"
)
echo [%date% %time%] paso12 MCP resuelto STATUS=!MCP_STATUS! ARGS=!MCP_ARGS! >> "%DBGLOG%"
:: Marca de goto para SPEC - se resuelve despues de KV_DRAFT_ARGS (post BIN_OK)
set "SPEC_ARGS="
set "SPEC_STATUS=Desactivado"
set "SPEC_CHOICE=none"
if "!VAL_MTP!"=="1" set "SPEC_CHOICE=mtp"
if "!VAL_DFLASH!"=="1" set "SPEC_CHOICE=dflash"
if "!VAL_MTP!"=="0" if "!SPEC_CHOICE!"=="mtp" set "SPEC_CHOICE=none"
if "!VAL_DFLASH!"=="0" if "!SPEC_CHOICE!"=="dflash" set "SPEC_CHOICE=none"
echo [%date% %time%] paso13 SPEC choice: !SPEC_CHOICE! >> "%DBGLOG%"

:: Resolver Analizador de Imagen (MMProj / Vision) — antes del banner para mostrarlo
set "MMPROJ_ARGS="
set "MMPROJ_STATUS=Desactivado"
if "!VAL_MMPROJ!"=="1" if NOT "!VAL_MMPROJPATH!"=="" if exist "!VAL_MMPROJPATH!" (
    set "MMPROJ_ARGS=--mmproj !VAL_MMPROJPATH! --no-mmproj-offload"
    for %%F in ("!VAL_MMPROJPATH!") do set "MMPROJ_FNAME=%%~nxF"
    set "MMPROJ_STATUS=ACTIVO [CPU] [!MMPROJ_FNAME!]"
)
echo [%date% %time%] paso13b MMPROJ=!MMPROJ_STATUS! >> "%DBGLOG%"

cd /d "!LLAMA_DIR!"

set "BIN_EXE=%LLAMA_DIR%\build-inkling2\bin\Release\llama-server.exe"
if exist "!BIN_EXE!" goto BIN_OK
set "BIN_EXE=%LLAMA_DIR%\build\bin\Release\llama-server.exe"
if exist "!BIN_EXE!" goto BIN_OK
set "BIN_EXE=%LLAMA_DIR%\build\bin\llama-server.exe"
if exist "!BIN_EXE!" goto BIN_OK
set "BIN_EXE=%LLAMA_DIR%\llama-server.exe"
if exist "!BIN_EXE!" goto BIN_OK
set "BIN_EXE=%CUSTOM_DIR%\llama-server.exe"
if exist "!BIN_EXE!" goto BIN_OK
echo.
echo [!] llama-server.exe NOT FOUND in:
echo     %LLAMA_DIR%\build-inkling2\bin\Release\llama-server.exe
echo     %LLAMA_DIR%\build\bin\Release\llama-server.exe
echo     %LLAMA_DIR%\build\bin\llama-server.exe
echo     %LLAMA_DIR%\llama-server.exe
echo [!] Build first (compilar_para_5080.ps1) or restore the binary.
echo [!] Press a key to close...
pause >nul
exit /b 1
:BIN_OK
echo [%date% %time%] paso15 BIN_EXE=!BIN_EXE! >> "%DBGLOG%"

:: Resolver KV Cache (q4_0 por defecto, q8_0 para calidad+velocidad, f16 para máxima calidad; f4 NO es soportado por el binario)
set "KV_ARGS=-ctk q4_0 -ctv q4_0"
if "!VAL_KV!"=="q8_0" set "KV_ARGS=-ctk q8_0 -ctv q8_0"
if "!VAL_KV!"=="f16" set "KV_ARGS=-ctk f16 -ctv f16"

:: Resolver KV Cache Draft (MTP): default = no setear (f16 del motor, comportamiento actual)
set "KV_DRAFT_ARGS="
if /I "!VAL_KVD!"=="q4_0" set "KV_DRAFT_ARGS=--spec-draft-type-k q4_0 --spec-draft-type-v q4_0"
if /I "!VAL_KVD!"=="f16"  set "KV_DRAFT_ARGS=--spec-draft-type-k f16 --spec-draft-type-v f16"
if /I "!VAL_KVD!"=="q8_0" set "KV_DRAFT_ARGS=--spec-draft-type-k q8_0 --spec-draft-type-v q8_0"
if /I "!VAL_KVD!"=="bf16" set "KV_DRAFT_ARGS=--spec-draft-type-k bf16 --spec-draft-type-v bf16"

:: Resolver SPEC definitivo (ahora que KV_DRAFT_ARGS ya esta definido)
if "!SPEC_CHOICE!"=="dflash" (
    if exist "!VAL_DRAFTPATH!" (
        echo !VAL_DRAFTPATH! | findstr /i "dspark" >nul
        if !errorlevel! equ 0 (
            set "SPEC_ARGS=--spec-type draft-dspark --spec-draft-n-max 3 --model-draft "!VAL_DRAFTPATH!" !KV_DRAFT_ARGS!"
            set "SPEC_STATUS=draft-dspark n=3 + DSpark Drafter"
        ) else (
            set "SPEC_ARGS=--spec-type draft-dflash --spec-draft-n-max 15 --model-draft "!VAL_DRAFTPATH!" !KV_DRAFT_ARGS!"
            set "SPEC_STATUS=draft-dflash n=15 + Muse Glimmer"
        )
    ) else (
        echo  [!] Drafter activado pero archivo no existe: !VAL_DRAFTPATH!
        set "SPEC_ARGS="
        set "SPEC_STATUS=Sin drafter - no encontrado"
    )
) else if "!SPEC_CHOICE!"=="mtp" (
    for %%D in ("!MODEL_PATH!") do set "MODEL_DIR=%%~dpD"
    set "MTP_FILE="
    for /f "delims=" %%F in ('dir /b /s "!MODEL_DIR!mtp-*.gguf" 2^>nul') do set "MTP_FILE=%%F"
    if not "!MTP_FILE!"=="" (
        set "SPEC_ARGS=--spec-type draft-mtp --spec-draft-n-max !VAL_DRAFTMAX! --draft-p-min !VAL_DRAFTPMIN! -md "!MTP_FILE!" !KV_DRAFT_ARGS!"
        set "SPEC_STATUS=draft-mtp n=!VAL_DRAFTMAX! p-min=!VAL_DRAFTPMIN! + MTP GGUF"
    ) else (
        set "SPEC_ARGS=--spec-type draft-mtp --spec-draft-n-max !VAL_DRAFTMAX! --draft-p-min !VAL_DRAFTPMIN! !KV_DRAFT_ARGS!"
        set "SPEC_STATUS=draft-mtp n=!VAL_DRAFTMAX! p-min=!VAL_DRAFTPMIN! (head interno)"
    )
) else (
    set "SPEC_ARGS="
    set "SPEC_STATUS=Desactivado"
)

:: Limpiar: ningún modelo tiene limitadores de ctx/ngl; el usuario elige libremente.
:: (Fallback de -ngl 99 solo si launch_state.json no aporta ngl.)
if "!VAL_NGL!"=="" set "VAL_NGL=99"

:: Resolver Reasoning Budget
set "REASONING_ARGS="
if NOT "!VAL_REASONING!"=="" if /I NOT "!VAL_REASONING!"=="auto" set "REASONING_ARGS=!REASONING_ARGS! --reasoning !VAL_REASONING!"
if "!VAL_REASON_PRES!"=="1" set "REASONING_ARGS=!REASONING_ARGS! --reasoning-preserve"
if NOT "!VAL_REASON_FMT!"=="" set "REASONING_ARGS=!REASONING_ARGS! --reasoning-format !VAL_REASON_FMT!"
if NOT "!VAL_REASON_BUD!"=="" set "REASONING_ARGS=!REASONING_ARGS! --reasoning-budget !VAL_REASON_BUD!"
if /I NOT "!VAL_REASON_FMT!"=="deepseek" set "REASONING_ARGS=!REASONING_ARGS! --reasoning-budget-message ^</think^>"
if defined REASONING_ARGS set "REASONING_ARGS=!REASONING_ARGS:~1!"

:: Sanitizar sampling: reemplazar comas por puntos
if defined VAL_TEMP set "VAL_TEMP=!VAL_TEMP:,=.!"
if defined VAL_TOPP set "VAL_TOPP=!VAL_TOPP:,=.!"
if defined VAL_MINP set "VAL_MINP=!VAL_MINP:,=.!"
if defined VAL_PRESENCE set "VAL_PRESENCE=!VAL_PRESENCE:,=.!"
if defined VAL_REPEAT set "VAL_REPEAT=!VAL_REPEAT:,=.!"

:: Resolver Sampling
set "SAMPLING_ARGS=--temp !VAL_TEMP! --top-p !VAL_TOPP! --top-k !VAL_TOPK! --min-p !VAL_MINP! --presence-penalty !VAL_PRESENCE!"
if defined VAL_REPEAT if NOT "!VAL_REPEAT!"=="1.0" if NOT "!VAL_REPEAT!"=="1.00" set "SAMPLING_ARGS=!SAMPLING_ARGS! --repeat-penalty !VAL_REPEAT!"

:: Optimizacion GPU (relojes; solo funciona como Administrador)
nvidia-smi -pm 1 >nul 2>&1
nvidia-smi -lgc 3090 >nul 2>&1
nvidia-smi -lmc 14001 >nul 2>&1

:: Banner Final (identico al formato de consola detallado)
set "CTX_LABEL=!VAL_CTX! (valor crudo)"
if "!VAL_CTX!"=="32768" set "CTX_LABEL=32768 (32K)"
if "!VAL_CTX!"=="65536" set "CTX_LABEL=65536 (64K)"
if "!VAL_CTX!"=="131072" set "CTX_LABEL=131072 (128K)"
if "!VAL_CTX!"=="163840" set "CTX_LABEL=163840 (160K)"
if "!VAL_CTX!"=="196608" set "CTX_LABEL=196608 (192K)"
if "!VAL_CTX!"=="262144" set "CTX_LABEL=262144 (256K)"

set "MOE_BANNER=OFF"
if NOT "!MOE_ARGS!"=="" set "MOE_BANNER=!MOE_ARGS!"
set "ENGRAM_BANNER=OFF"
if NOT "!ENGRAM_ARGS!"=="" set "ENGRAM_BANNER=!ENGRAM_ARGS!"
set "THREADS_BANNER=default"
if NOT "!VAL_THREADS!"=="" set "THREADS_BANNER=-t !VAL_THREADS!"
set "UB_BANNER=default"
if NOT "!B_ARGS!"=="" set "UB_BANNER=!VAL_BATCH!"

cls
color 0B
echo.
echo  ==========================================================
echo   MODEL : !MODEL_NAME!
echo  ----------------------------------------------------------
echo   Origen     : !MODEL_CREATOR! (!MODEL_QUANT! ^| !MODEL_SIZE!)
echo   Ruta       : !MODEL_PATH!
echo   Ctx        : !CTX_LABEL!
echo   GPU layers : -ngl !VAL_NGL!
echo   Threads    : !THREADS_BANNER!
echo   CPU MoE    : !MOE_BANNER!
echo   Spec/MTP   : !SPEC_STATUS!
echo   Predict    : -np !VAL_NP!
echo   n_batch    : default (-b, no flag)
echo   n_ubatch   : !UB_BANNER!
echo   KV cache   : !KV_ARGS! (Draft: !VAL_KVD!)
echo   Flash attn : ON (hardcoded --flash-attn on)
echo   Vision/fit : !MMPROJ_STATUS!, Fit OFF (--fit not set)
echo   Engram     : !ENGRAM_BANNER!
echo   Sampling   : !SAMPLING_ARGS!
echo   Reasoning  : !REASONING_ARGS!
echo   MCP/Web    : !MCP_STATUS!
echo   Template   : --jinja
echo   URL        : !ESC![4m!ESC!]8;;!URL_LOCAL!!ESCBS!!URL_LOCAL!!ESC!]8;;!ESCBS!!ESC![0m
if "!VAL_LAN!"=="1" (
    echo   LAN-IP     : !ESC![4m!ESC!]8;;!URL_LAN_IP!!ESCBS!!URL_LAN_IP!!ESC!]8;;!ESCBS!!ESC![0m
    echo   LAN-Name   : !ESC![4m!ESC!]8;;!URL_LAN_NAME!!ESCBS!!URL_LAN_NAME!!ESC!]8;;!ESCBS!!ESC![0m
)
echo  ==========================================================
echo.
echo [%date% %time%] paso14 banner completo, lanzando server >> "%DBGLOG%"
echo [%date% %time%] paso15 SPEC=!SPEC_STATUS! SAMPLING=!SAMPLING_ARGS! REASONING=!REASONING_ARGS! MMPROJ=!MMPROJ_STATUS! ENGRAM=!ENGRAM_ARGS! MOE=!MOE_ARGS! >> "%DBGLOG%"

"!BIN_EXE!" -m "!MODEL_PATH!" !ENGRAM_ARGS! !THREADS_ARGS! --flash-attn on -ngl !VAL_NGL! !MOE_ARGS! -c !VAL_CTX! -np !VAL_NP! !B_ARGS! !KV_ARGS! !MCP_ARGS! !SPEC_ARGS! !SAMPLING_ARGS! !REASONING_ARGS! !MMPROJ_ARGS! --jinja --host !L_HOST! --port !REAL_PORT!
echo [%date% %time%] server termino exit=%errorlevel% >> "%DBGLOG%"

:: Restauración automática de frecuencias dinámicas por defecto al cerrar el servidor
nvidia-smi -rgc >nul 2>&1
nvidia-smi -rmc >nul 2>&1

echo.
echo ─────────────────────────────────────────────────────────
echo  [SERVER] Process finished (exit code: %errorlevel%)
if %errorlevel% neq 0 (
    echo  [!] Server exited with an error. Check the message above.
    echo  [!] Diagnostic log: %DBGLOG%
)
echo  Press a key to close...
echo ─────────────────────────────────────────────────────────
pause >nul
