param(
    [string]$ModelPath = "",
    [string]$ConfigJson = "",
    [string]$Lang = "es",
    [switch]$CliRun,
    [switch]$CliList,
    [string]$CliAnnotateId = "",
    [string]$Note = "",
    [string]$CliSetId = "",
    [string]$CliAnalyzeId = "",
    [string]$CliExportBatId = "",
    [string]$ProMode = "",
    [string]$OutSetFile = "",
    [switch]$MockRun
)

$ErrorActionPreference = "Continue"
$CUSTOM_DIR = $PSScriptRoot
$REPO_ROOT = Split-Path $CUSTOM_DIR -Parent
$BENCH_DATA_FILE = Join-Path $CUSTOM_DIR "benchmarks_data.json"
$BENCH_DIR = Join-Path $CUSTOM_DIR "benchmarks"
$BENCH_HTML = Join-Path $BENCH_DIR "index.html"
$PROMPT_FILE = Join-Path $CUSTOM_DIR "benchmark_prompt.txt"
$PORT = 5050

if (-not (Test-Path $BENCH_DIR)) { New-Item -ItemType Directory -Path $BENCH_DIR -Force | Out-Null }

function Get-ServerExe {
    $candidates = @(
        (Join-Path $REPO_ROOT "build-inkling2\bin\Release\llama-server.exe"),
        (Join-Path $REPO_ROOT "build\bin\Release\llama-server.exe"),
        (Join-Path $REPO_ROOT "build\bin\llama-server.exe"),
        (Join-Path $REPO_ROOT "llama-server.exe"),
        (Join-Path $CUSTOM_DIR "llama-server.exe")
    )
    foreach ($c in $candidates) {
        if (Test-Path $c) { return $c }
    }
    return ""
}

function Load-BenchData {
    if (Test-Path $BENCH_DATA_FILE) {
        try {
            $raw = Get-Content $BENCH_DATA_FILE -Raw | ConvertFrom-Json
            $ht = @{}
            foreach ($p in $raw.PSObject.Properties) {
                $ht[$p.Name] = @($p.Value)
            }
            return $ht
        } catch {}
    }
    return @{}
}

function Save-BenchData($data) {
    $data | ConvertTo-Json -Depth 10 | Out-File $BENCH_DATA_FILE -Force -Encoding utf8
}

function Format-CtxShort($ctx) {
    switch ("$ctx") {
        "32768"   { return "32K" }
        "65536"   { return "64K" }
        "131072"  { return "128K" }
        "163840"  { return "160K" }
        "196608"  { return "192K" }
        "262144"  { return "256K" }
        "524288"  { return "512K" }
        "1048576" { return "1M" }
        default   { return "$ctx" }
    }
}

function Get-ConfigFingerprint($cfg) {
    $keys = @("ctx","ngl","np","ub","kv","kvD","mtp","draftMax","draftPMin","dflash","dspark","mmproj","temp","topP","topK","minP","presenceP","repeatP","threads","nCpuMoe","loadMode","lazyMode","overrideTensor","moeCacheMib","reasoning","reasoningPreserve","reasoningFormat","reasoningBudget","reasoningEffort")
    $parts = foreach ($k in $keys) { "$k=$($cfg.$k)" }
    return ($parts -join "|")
}

function Save-UniqueBenchEntry([string]$modelKey, $entry) {
    $data = Load-BenchData
    if (-not $data.ContainsKey($modelKey)) { $data[$modelKey] = @() }
    $newFp = Get-ConfigFingerprint $entry.config
    $kept = New-Object System.Collections.Generic.List[object]
    foreach ($old in @($data[$modelKey])) {
        if ($old.config -and ((Get-ConfigFingerprint $old.config) -eq $newFp)) {
            if (-not $entry.annotation -and $old.annotation) { $entry.annotation = $old.annotation }
            if ($old.runDir -and ($old.runDir -ne $entry.runDir) -and (Test-Path $old.runDir)) {
                Remove-Item $old.runDir -Recurse -Force -ErrorAction SilentlyContinue
            }
        } else {
            $kept.Add($old)
        }
    }
    $kept.Add($entry)
    $data[$modelKey] = $kept.ToArray()
    Save-BenchData $data
    return $data[$modelKey]
}

function Get-SafeSlug([string]$text) {
    if (-not $text) { return "unknown" }
    $s = ($text -replace '[^a-zA-Z0-9._-]+', '_').Trim('_')
    if (-not $s) { return "unknown" }
    return $s
}

function Get-ConfigSlug($cfg) {
    $ctxS = Format-CtxShort $cfg.ctx
    $ubS = if ($cfg.ub -and $cfg.ub -ne "Default") { "ub$($cfg.ub)" } else { "ubDef" }
    $nglS = "ngl$($cfg.ngl)"
    $mtpS = if ($cfg.mtp -eq "1") { "mtpONn$($cfg.draftMax)" } else { "mtpOFF" }
    $moeS = if ($cfg.nCpuMoe) { "moe$($cfg.nCpuMoe)" } else { "moeOFF" }
    $kvS = "kv$($cfg.kv)"
    $tS = "t$($cfg.temp)"
    $rbS = "rb$($cfg.reasoningBudget)"
    $mmS = if ($cfg.mmproj -eq "1") { "_mm" } else { "" }
    return (Get-SafeSlug "${ctxS}_${ubS}_${nglS}_${mtpS}_${moeS}_${kvS}_${tS}_${rbS}${mmS}")
}

function Get-RunPaths($cfg, [string]$runId) {
    $mName = if ($cfg.modelPath) { [IO.Path]::GetFileNameWithoutExtension((Split-Path $cfg.modelPath -Leaf)) } else { "unknown_model" }
    $mSlug = Get-SafeSlug $mName
    $cSlug = Get-ConfigSlug $cfg
    $runsRoot = Join-Path $BENCH_DIR "runs"
    $runDir = Join-Path (Join-Path $runsRoot $mSlug) "${cSlug}_${runId}"
    $htmlDir = Join-Path $runDir "html"
    $logsDir = Join-Path $runDir "logs"
    $reportsDir = Join-Path $runDir "reports"
    foreach ($d in @($runDir, $htmlDir, $logsDir, $reportsDir)) {
        if (-not (Test-Path $d)) { New-Item -ItemType Directory -Path $d -Force | Out-Null }
    }
    return [ordered]@{
        runDir     = $runDir
        htmlDir    = $htmlDir
        logsDir    = $logsDir
        reportsDir = $reportsDir
        htmlPath   = (Join-Path $htmlDir "index.html")
        logPath    = (Join-Path $logsDir "runner.log")
        srvLogPath = (Join-Path $logsDir "server.log")
        reportPath = (Join-Path $reportsDir "report.json")
        metaPath   = (Join-Path $runDir "meta.json")
    }
}

function Sanitize-BatPath([string]$p) {
    if (-not $p) { return "" }
    $up = $env:USERPROFILE
    if ($up -and $p.StartsWith($up, [System.StringComparison]::OrdinalIgnoreCase)) {
        return "%USERPROFILE%" + $p.Substring($up.Length)
    }
    return $p
}

function Export-BenchmarkBat($row) {
    $c = $row.config
    $expDir = Join-Path $BENCH_DIR "exported_bats"
    if (-not (Test-Path $expDir)) { New-Item -ItemType Directory -Path $expDir -Force | Out-Null }
    $mStem = if ($c.modelPath) { [IO.Path]::GetFileNameWithoutExtension((Split-Path $c.modelPath -Leaf)) } else { "model" }
    $mSlug = Get-SafeSlug $mStem
    $cSlug = Get-ConfigSlug $c
    $batName = "run_${mSlug}_${cSlug}_$($row.id).bat"
    $batPath = Join-Path $expDir $batName

    $modelPathBat = Sanitize-BatPath ([string]$c.modelPath)
    $ctxVal = if ($c.ctx) { "$($c.ctx)" } else { "131072" }
    $nglVal = if ($c.ngl) { "$($c.ngl)" } else { "99" }
    $ncpuMoe = if ($c.nCpuMoe) { "$($c.nCpuMoe)" } else { "0" }
    $moeFlagLine = if ($c.nCpuMoe) { 'set "MOE_FLAG=--n-cpu-moe !NCPU_MOE!"' } else { 'set "MOE_FLAG="' }
    $draftNmax = if ($c.draftMax) { "$($c.draftMax)" } else { "3" }
    $mtpFlagLine = if ($c.mtp -eq "1") { 'set "MTP_FLAG=--spec-type draft-mtp --spec-draft-n-max !DRAFT_NMAX!"' } else { 'set "MTP_FLAG="' }
    $mtpBanner = if ($c.mtp -eq "1") { "!MTP_FLAG!" } else { "OFF (mas estable y +VRAM)" }

    $engramParts = New-Object System.Collections.Generic.List[string]
    if ($c.loadMode) { $engramParts.Add("--load-mode $($c.loadMode)") }
    if ($c.lazyMode) { $engramParts.Add("--lazy-mode $($c.lazyMode)") }
    if ($c.overrideTensor) { $engramParts.Add("-ot $($c.overrideTensor)") }
    if ($null -ne $c.moeCacheMib -and "$($c.moeCacheMib)" -ne "") { $engramParts.Add("--moe-cache-mib $($c.moeCacheMib)") }
    $engramStr = $engramParts -join " "

    $npVal = if ($c.np) { "$($c.np)" } else { "1" }
    $ctkVal = if ($c.kv) { "$($c.kv)" } else { "q4_0" }
    $ctvVal = if ($c.kvD) { "$($c.kvD)" } else { $ctkVal }
    $tempVal = if ($null -ne $c.temp -and "$($c.temp)" -ne "") { "$($c.temp)" } else { "0.7" }
    $topPVal = if ($null -ne $c.topP -and "$($c.topP)" -ne "") { "$($c.topP)" } else { "0.95" }
    $topKVal = if ($null -ne $c.topK -and "$($c.topK)" -ne "") { "$($c.topK)" } else { "20" }
    $minPVal = if ($null -ne $c.minP -and "$($c.minP)" -ne "") { "$($c.minP)" } else { "0.00" }
    $presVal = if ($null -ne $c.presenceP -and "$($c.presenceP)" -ne "") { "$($c.presenceP)" } else { "0.00" }
    $reasFmt = if ($c.reasoningFormat) { "$($c.reasoningFormat)" } else { "deepseek" }
    $reasBud = if ($null -ne $c.reasoningBudget -and "$($c.reasoningBudget)" -ne "") { "$($c.reasoningBudget)" } else { "2048" }
    $reasEff = if ($c.reasoningEffort) { "$($c.reasoningEffort)" } else { "medium" }
    $threadsVal = if ($c.threads) { "$($c.threads)" } else { "12" }
    $ubVal = if ($c.ub -and $c.ub -ne "Default") { "$($c.ub)" } else { "" }
    $ubCmdLine = if ($ubVal) { '  -ub !UBATCH! ^' } else { '' }
    $ubBanner = if ($ubVal) { '!UBATCH!' } else { '512 (default -ub, no flag)' }

    $mmprojArgLine = ""
    $visionBanner = "Vision OFF (no mmproj), Fit OFF (--fit not set)"
    if ($c.mmproj -eq "1" -and $c.mmprojPath) {
        $mmP = Sanitize-BatPath ([string]$c.mmprojPath)
        $mmprojArgLine = "  --mmproj `"$mmP`" ^"
        $visionBanner = "Vision ON ($mmP), Fit OFF (--fit not set)"
    }

    $ctxShort = Format-CtxShort $ctxVal
    $benchSummary = "PP $($row.ppMean) t/s | TG $($row.tgMean) t/s | ID $($row.id)"

    $batLines = @(
        '@echo off',
        'setlocal enabledelayedexpansion',
        'chcp 65001 >nul 2>&1',
        'color 0B',
        '',
        'set "LLAMA_DIR=%~dp0"',
        'if "%LLAMA_DIR:~-1%"=="\" set "LLAMA_DIR=%LLAMA_DIR:~0,-1%"',
        'if not exist "%LLAMA_DIR%\llama-server.exe" (',
        '    if exist "%LLAMA_DIR%\..\llama-server.exe" (',
        '        for %%I in ("%LLAMA_DIR%\..") do set "LLAMA_DIR=%%~fI"',
        '    ) else if exist "%LLAMA_DIR%\..\..\llama-server.exe" (',
        '        for %%I in ("%LLAMA_DIR%\..\..") do set "LLAMA_DIR=%%~fI"',
        '    ) else if exist "%LLAMA_DIR%\..\..\..\llama-server.exe" (',
        '        for %%I in ("%LLAMA_DIR%\..\..\..") do set "LLAMA_DIR=%%~fI"',
        '    )',
        ')',
        'cd /d "%LLAMA_DIR%"',
        '',
        'REM ===== MODEL =====',
        "set `"MODEL_PATH=$modelPathBat`"",
        'set "BIN_EXE=%LLAMA_DIR%\llama-server.exe"',
        '',
        "REM ===== CONFIG: $ctxShort contexto ($benchSummary) =====",
        "set `"CTX=$ctxVal`"",
        "set `"NGL=$nglVal`"",
        "set `"NCPU_MOE=$ncpuMoe`"",
        "set `"DRAFT_NMAX=$draftNmax`"",
        'REM TOGGLE: para APAGAR el MoE offload, pon  set "MOE_FLAG="  (sin nada despues de =)',
        $moeFlagLine,
        'REM TOGGLE: para ENCENDER el MTP (draft), pon  set "MTP_FLAG=--spec-type draft-mtp --spec-draft-n-max !DRAFT_NMAX!"',
        $mtpFlagLine,
        "set `"ENGRAM=$engramStr`"",
        "set `"NP=$npVal`"",
        "set `"CTK=$ctkVal`"",
        "set `"CTV=$ctvVal`"",
        "set `"TEMP=$tempVal`"",
        "set `"TOPP=$topPVal`"",
        "set `"TOPK=$topKVal`"",
        "set `"MINP=$minPVal`"",
        "set `"PRESENCE=$presVal`"",
        "set `"REASON_FORMAT=$reasFmt`"",
        "set `"REASON_BUDGET=$reasBud`"",
        "set `"REASON_EFFORT=$reasEff`"",
        'set "HOST=127.0.0.1"',
        'set "PORT=5050"',
        'set "BATCH="',
        "set `"UBATCH=$ubVal`"",
        'REM ==============================================================',
        '',
        'for %%M in ("%MODEL_PATH%") do set "MODEL_NAME=%%~nxM"',
        'set "MODEL_SOURCE=local"',
        'set "MODEL_ARGS=-m "%MODEL_PATH%""',
        '',
        'if not exist "%BIN_EXE%" (',
        '    echo [ERROR] No llama-server.exe en %LLAMA_DIR%',
        '    pause',
        '    exit /b 1',
        ')',
        '',
        'if not exist "%MODEL_PATH%" (',
        '    echo [ERROR] Model not found:',
        '    echo   %MODEL_PATH%',
        '    pause',
        '    exit /b 1',
        ')',
        '',
        "title !MODEL_NAME! - RTX 5080 16GB ($ctxShort temp $tempVal)",
        '',
        'taskkill /f /im llama-server.exe >nul 2>&1',
        'ping -n 2 127.0.0.1 >nul',
        '',
        'set "CTX_LABEL=!CTX! (valor crudo)"',
        'if "!CTX!"=="32768" set "CTX_LABEL=32768 (32K)"',
        'if "!CTX!"=="65536" set "CTX_LABEL=65536 (64K)"',
        'if "!CTX!"=="131072" set "CTX_LABEL=131072 (128K)"',
        'if "!CTX!"=="196608" set "CTX_LABEL=196608 (192K)"',
        'if "!CTX!"=="262144" set "CTX_LABEL=262144 (256K)"',
        '',
        'echo.',
        'echo  ==========================================================',
        'echo   MODEL : !MODEL_NAME!',
        'echo  ----------------------------------------------------------',
        'echo   Origen    : !MODEL_SOURCE!',
        'echo   Ruta      : %MODEL_PATH%',
        'echo   Ctx       : !CTX_LABEL!',
        'echo   GPU layers : -ngl !NGL!',
        'echo   CPU MoE    : !MOE_FLAG!   [apagar: set "MOE_FLAG=" ]',
        "echo   MTP draft  : $mtpBanner",
        'echo   Predict    : -np !NP!',
        'echo   n_batch    : !BATCH! (default -b, no flag)',
        "echo   n_ubatch   : $ubBanner",
        'echo   KV cache   : -ctk !CTK! -ctv !CTV!',
        'echo   Flash attn : ON (hardcoded --flash-attn on)',
        "echo   Vision/fit : $visionBanner",
        'echo   Engram     : !ENGRAM!',
        'echo   Sampling   : --temp !TEMP! --top-p !TOPP! --top-k !TOPK! --min-p !MINP! --presence-penalty !PRESENCE!',
        'echo   Reasoning  : --reasoning on --reasoning-preserve --reasoning-format !REASON_FORMAT! --reasoning-budget !REASON_BUDGET!',
        'echo   Template   : --jinja',
        'echo   URL        : http://!HOST!:!PORT!/#/',
        'echo  ----------------------------------------------------------',
        "echo   Bench      : $benchSummary",
        'echo  ==========================================================',
        'echo.',
        '',
        '"%BIN_EXE%" ^',
        '  %MODEL_ARGS% ^'
    )
    if ($mmprojArgLine) { $batLines += $mmprojArgLine }
    if ($engramStr) { $batLines += '  !ENGRAM! ^' }
    $batLines += @(
        "  -t $threadsVal ^",
        '  --flash-attn on ^',
        '  -ngl !NGL! ^',
        '  %MOE_FLAG% ^',
        '  -c !CTX! ^',
        '  -np !NP! ^'
    )
    if ($ubCmdLine) { $batLines += $ubCmdLine }
    $batLines += @(
        '  -ctk !CTK! -ctv !CTV! ^',
        '  %MTP_FLAG% ^',
        '  --temp !TEMP! ^',
        '  --top-p !TOPP! ^',
        '  --top-k !TOPK! ^',
        '  --min-p !MINP! ^',
        '  --presence-penalty !PRESENCE! ^',
        '  --reasoning on ^',
        '  --reasoning-preserve ^',
        '  --reasoning-format !REASON_FORMAT! ^',
        '  --reasoning-budget !REASON_BUDGET! ^',
        '  --jinja ^',
        '  --host !HOST! ^',
        '  --port !PORT!',
        '',
        'echo.',
        'echo [SERVER] Finished (exit %errorlevel%).',
        'pause'
    )

    $utf8NoBom = New-Object System.Text.UTF8Encoding($false)
    [System.IO.File]::WriteAllText($batPath, ($batLines -join "`r`n") + "`r`n", $utf8NoBom)
    return $batPath
}

function Get-FullTooltip($row) {
    $c = $row.config
    $mtpFlag = if ($c.mtp -eq "1") { "--spec-type draft-mtp --spec-draft-n-max $($c.draftMax) --draft-p-min $($c.draftPMin)" } else { "OFF" }
    $moeFlag = if ($c.nCpuMoe) { "--n-cpu-moe $($c.nCpuMoe)" } else { "OFF" }
    $engram = @()
    if ($c.loadMode) { $engram += "--load-mode $($c.loadMode)" }
    if ($c.lazyMode) { $engram += "--lazy-mode $($c.lazyMode)" }
    if ($c.overrideTensor) { $engram += "-ot $($c.overrideTensor)" }
    if ($c.moeCacheMib -ne "" -and $null -ne $c.moeCacheMib) { $engram += "--moe-cache-mib $($c.moeCacheMib)" }
    $engramStr = if ($engram.Count -gt 0) { $engram -join " " } else { "OFF" }
    $reasEffort = if ($c.reasoningEffort) { $c.reasoningEffort } else { "Sin flag (auto)" }
    return @"
Modelo: $(Split-Path $c.modelPath -Leaf)
Fecha: $($row.timestamp)
Ctx: $($c.ctx) ($(Format-CtxShort $c.ctx)) | NGL: $($c.ngl) | NP: $($c.np) | uBatch: $($c.ub) | Threads: $(if($c.threads){$c.threads}else{"auto"})
KV Cache: -ctk $($c.kv) -ctv $($c.kv) | KV Draft: $($c.kvD)
MTP_FLAG: $mtpFlag
MOE_FLAG: $moeFlag
Engram: $engramStr
Vision/MMProj: $(if($c.mmproj -eq "1"){"ON"}else{"OFF"})
Sampling: temp=$($c.temp) | top_p=$($c.topP) | top_k=$($c.topK) | min_p=$($c.minP) | presence=$($c.presenceP) | repeat=$($c.repeatP)
Reasoning: mode=$($c.reasoning) | preserve=$($c.reasoningPreserve) | format=$($c.reasoningFormat) | budget=$($c.reasoningBudget) | effort=$reasEffort
Prefill: Max=$($row.ppMax) t/s | Media=$($row.ppMean) t/s
Decode: Max=$($row.tgMax) t/s | Media=$($row.tgMean) t/s
Tokens: prompt=$($row.promptTokens) | gen=$($row.genTokens) | Tiempo=$($row.elapsedSec)s
"@
}

function Get-Score($row) {
    $ctxNum = 0
    if ("$($row.config.ctx)" -match "^\d+$") { $ctxNum = [double]$row.config.ctx }
    $ctxK = $ctxNum / 1024.0
    $tg = [double]$row.tgMean
    $pp = [double]$row.ppMean
    # Prioriza modelos pesados/contexto largo (128K/256K) con buena velocidad (>=50 t/s)
    return ($ctxK * 2.5) + ($tg * 3.0) + ($pp * 0.05)
}

function Get-SortedBenchmarks($modelKey) {
    $data = Load-BenchData
    if (-not $data.ContainsKey($modelKey)) { return @() }
    $rows = @($data[$modelKey])
    return @($rows | Sort-Object { Get-Score $_ } -Descending)
}

function Build-ServerArgs($cfg) {
    $argsList = @("-m", "`"$($cfg.modelPath)`"")
    if ($cfg.loadMode) { $argsList += @("--load-mode", $cfg.loadMode) }
    if ($cfg.lazyMode) { $argsList += @("--lazy-mode", $cfg.lazyMode) }
    if ($cfg.overrideTensor) { $argsList += @("-ot", $cfg.overrideTensor) }
    if ($null -ne $cfg.moeCacheMib -and "$($cfg.moeCacheMib)" -ne "") { $argsList += @("--moe-cache-mib", "$($cfg.moeCacheMib)") }
    if ($cfg.threads) { $argsList += @("-t", $cfg.threads) }
    $argsList += @("--flash-attn", "on", "-ngl", $cfg.ngl)
    if ($cfg.nCpuMoe) { $argsList += @("--n-cpu-moe", $cfg.nCpuMoe) }
    $argsList += @("-c", $cfg.ctx, "-np", $cfg.np)
    if ($cfg.ub -and $cfg.ub -ne "Default") { $argsList += @("-ub", $cfg.ub) }
    $kv = if ($cfg.kv) { $cfg.kv } else { "q4_0" }
    $argsList += @("-ctk", $kv, "-ctv", $kv)

    if ($cfg.dflash -eq "1" -and $cfg.draftPath -and (Test-Path $cfg.draftPath)) {
        if ($cfg.draftPath -match "dspark") {
            $argsList += @("--spec-type", "draft-dspark", "--spec-draft-n-max", "3", "--model-draft", "`"$($cfg.draftPath)`"")
        } else {
            $argsList += @("--spec-type", "draft-dflash", "--spec-draft-n-max", "15", "--model-draft", "`"$($cfg.draftPath)`"")
        }
    }
    elseif ($cfg.mtp -eq "1") {
        $dMax = if ($cfg.draftMax) { $cfg.draftMax } else { "2" }
        $dPMin = if ($cfg.draftPMin) { $cfg.draftPMin } else { "0.00" }
        $argsList += @("--spec-type", "draft-mtp", "--spec-draft-n-max", $dMax, "--draft-p-min", $dPMin)
        $mDir = Split-Path $cfg.modelPath -Parent
        $mtpExt = Get-ChildItem -Path $mDir -Filter "mtp-*.gguf" -Recurse -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($mtpExt) { $argsList += @("-md", "`"$($mtpExt.FullName)`"") }
    }
    if ($cfg.kvD -and $cfg.kvD -ne "default") {
        $argsList += @("--spec-draft-type-k", $cfg.kvD, "--spec-draft-type-v", $cfg.kvD)
    }
    if ($cfg.mmproj -eq "1" -and $cfg.mmprojPath -and (Test-Path $cfg.mmprojPath)) {
        $argsList += @("--mmproj", "`"$($cfg.mmprojPath)`"", "--no-mmproj-offload")
    }
    $argsList += @("--temp", $cfg.temp, "--top-p", $cfg.topP, "--top-k", $cfg.topK, "--min-p", $cfg.minP, "--presence-penalty", $cfg.presenceP)
    if ($cfg.repeatP -and $cfg.repeatP -ne "1.0" -and $cfg.repeatP -ne "1.00") {
        $argsList += @("--repeat-penalty", $cfg.repeatP)
    }
    if ($cfg.reasoning -and $cfg.reasoning -ne "auto") { $argsList += @("--reasoning", $cfg.reasoning) }
    if ($cfg.reasoningPreserve -eq "1") { $argsList += "--reasoning-preserve" }
    if ($cfg.reasoningFormat) { $argsList += @("--reasoning-format", $cfg.reasoningFormat) }
    if ($cfg.reasoningBudget) { $argsList += @("--reasoning-budget", $cfg.reasoningBudget) }
    if ($cfg.reasoningEffort) { $argsList += @("--reasoning-effort", $cfg.reasoningEffort) }
    $argsList += @("--jinja", "--host", "127.0.0.1", "--port", "$PORT")
    return ($argsList -join " ")
}

function Format-Duration($sec) {
    $s = [int][math]::Round([double]$sec)
    $h = [int][math]::Floor($s / 3600)
    $m = [int][math]::Floor(($s % 3600) / 60)
    $r = $s % 60
    if ($h -gt 0) { return "${h}h ${m}m ${r}s" }
    if ($m -gt 0) { return "${m}m ${r}s" }
    return "${r}s"
}

function Get-HardwareSnapshot {
    $gpuName = "N/A"; $vramTot = 0; $vramFree = 0; $drv = "N/A"
    try {
        $nv = (& nvidia-smi --query-gpu=name,memory.total,memory.free,driver_version --format=csv,noheader,nounits 2>$null | Select-Object -First 1)
        if ($nv) {
            $parts = $nv -split ","
            if ($parts.Count -ge 4) {
                $gpuName = $parts[0].Trim()
                $vramTot = [int]$parts[1].Trim()
                $vramFree = [int]$parts[2].Trim()
                $drv = $parts[3].Trim()
            }
        }
    } catch {}
    $ramTotGB = 0; $ramFreeGB = 0; $osName = "Windows"
    try {
        $cs = Get-CimInstance Win32_ComputerSystem -ErrorAction SilentlyContinue
        $os = Get-CimInstance Win32_OperatingSystem -ErrorAction SilentlyContinue
        if ($cs) { $ramTotGB = [math]::Round($cs.TotalPhysicalMemory / 1GB, 1) }
        if ($os) {
            $ramFreeGB = [math]::Round($os.FreePhysicalMemory / 1MB, 2)
            $osName = "$($os.Caption) ($($os.Version))"
        }
    } catch {}
    $cpuName = "N/A"
    try {
        $cpu = Get-CimInstance Win32_Processor -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($cpu) { $cpuName = "$($cpu.Name) ($($cpu.NumberOfCores)C/$($cpu.NumberOfLogicalProcessors)T)" }
    } catch {}
    return [ordered]@{
        gpu       = $gpuName
        vramTotal = $vramTot
        vramFree  = $vramFree
        driver    = $drv
        ramTotal  = $ramTotGB
        ramFree   = $ramFreeGB
        cpu       = $cpuName
        os        = $osName
    }
}

function Test-SafetyGuard($cfg, $hw) {
    $ctxNum = 0
    if ("$($cfg.ctx)" -match "^\d+$") { $ctxNum = [int]$cfg.ctx }
    if ($hw.vramTotal -gt 0 -and $hw.vramTotal -le 16600) {
        if ($ctxNum -ge 262144 -and $cfg.mtp -eq "1") {
            return "BLOQUEADO (anti-crash): 256K + MTP excede los 16 GB VRAM/RAM y puede colgar Windows."
        }
        if ($ctxNum -ge 262144 -and ($cfg.modelPath -match "35B") -and (-not $cfg.nCpuMoe -or [int]$cfg.nCpuMoe -lt 16)) {
            return "BLOQUEADO (anti-crash): 35B a 256K requiere --n-cpu-moe >= 16 para no agotar VRAM."
        }
        if ($hw.vramFree -gt 0 -and $hw.vramFree -lt 11000) {
            return "BLOQUEADO (anti-crash): VRAM libre insuficiente ($($hw.vramFree) MiB < 11000 MiB)."
        }
    }
    if ($hw.ramFree -gt 0 -and $hw.ramFree -lt 4.2) {
        return "BLOQUEADO (anti-crash): RAM libre muy baja ($($hw.ramFree) GB < 4.2 GB). Cierra apps antes de ejecutar."
    }
    return ""
}

function Test-BenchResultStatus($htmlPath, $genTok, $maxTok, $logPath) {
    $status = "OK"
    $jsOk = $true
    $hasEndHtml = $false
    $web3dOk = $false
    $logErrors = @()
    if (-not $htmlPath -or -not (Test-Path $htmlPath)) {
        return @{ Status = "NO_HTML"; JsOk = $false; Web3DOk = $false; HasEndHtml = $false; LogErrors = @("No se genero el archivo HTML.") }
    }
    $html = Get-Content $htmlPath -Raw -ErrorAction SilentlyContinue
    $hasEndHtml = ($html -and $html.TrimEnd().EndsWith("</html>"))
    if ($genTok -ge $maxTok -or -not $hasEndHtml) {
        $status = "TRUNCATED"
    }
    if ($html -match '(?s)<script>(.*?)</script>') {
        $jsFile = Join-Path $BENCH_DIR "_tmp_js_check.js"
        $Matches[1] | Out-File $jsFile -Encoding utf8 -Force
        $null = (& node -c $jsFile 2>&1)
        if ($LASTEXITCODE -ne 0) {
            $jsOk = $false
            if ($status -eq "OK") { $status = "JS_ERROR" }
        }
        Remove-Item $jsFile -Force -ErrorAction SilentlyContinue
    } else {
        $jsOk = $false
        if ($status -eq "OK") { $status = "JS_ERROR" }
    }
    $hasScene = ($html -match 'THREE\.Scene') -and ($html -match 'WebGLRenderer') -and ($html -match 'makePerson') -and ($html -match 'requestAnimationFrame')
    $web3dOk = ($status -eq "OK" -and $jsOk -and $hasScene)
    $verifier = Join-Path $CUSTOM_DIR "verify_html_headless.js"
    if ($web3dOk -and (Test-Path $verifier)) {
        try {
            $vRaw = (& node $verifier $htmlPath 2>$null | Select-Object -Last 1)
            if ($vRaw) {
                $vObj = $vRaw | ConvertFrom-Json
                if (-not $vObj.ok) {
                    $web3dOk = $false
                    $status = "WEB_ERROR"
                    if ($vObj.errors) { $logErrors += @($vObj.errors) }
                }
            }
        } catch {}
    }
    if ($logPath -and (Test-Path $logPath)) {
        $errHits = Select-String -Path $logPath -Pattern "out of memory|CUDA error|failed to allocate|segmentation|exception" -ErrorAction SilentlyContinue | Select-Object -First 5
        foreach ($h in $errHits) { $logErrors += $h.Line.Trim() }
    }
    return @{ Status = $status; JsOk = $jsOk; Web3DOk = $web3dOk; HasEndHtml = $hasEndHtml; LogErrors = $logErrors }
}

function Get-AutomatedAnalysis($row, $allRowsForModel) {
    $c = $row.config
    $tg = [double]$row.tgMean
    $tgMax = [double]$row.tgMax
    $pp = [double]$row.ppMean
    $ppMax = [double]$row.ppMax
    $ctxNum = 0
    if ("$($c.ctx)" -match "^\d+$") { $ctxNum = [int]$c.ctx }
    $st = if ($row.status) { $row.status } else { "OK" }

    $good = @()
    $critical = @()
    $improve = @()

    if ($st -eq "OK") { $good += "Generacion one-shot completa (<html> cerrado, sintaxis JS valida con node -c)." }
    elseif ($st -eq "TRUNCATED") { $critical += "Salida TRUNCADA: alcanzo el limite de tokens o no cerro </html> (puede dar pantalla negra)." }
    elseif ($st -eq "JS_ERROR") { $critical += "Error de sintaxis JavaScript en el <script> generado (pantalla negra al abrir en navegador)." }
    else { $critical += "Estado anomalo: $st" }

    if ($tg -ge 50) { $good += "Velocidad de decode excelente ($tg t/s media, $tgMax t/s max >= 50 t/s)." }
    elseif ($tg -ge 30) { $improve += "Velocidad de decode moderada ($tg t/s media). Aceptable, pero por debajo del objetivo de 50 t/s." }
    else { $critical += "Velocidad de decode baja ($tg t/s media < 30 t/s): sesiones largas se sentiran lentas." }

    if ($pp -ge 200) { $good += "Prefill rapido ($pp t/s media): buena respuesta al cargar prompts grandes de codigo." }
    elseif ($pp -ge 100) { $improve += "Prefill medio ($pp t/s media): en proyectos grandes con mucho contexto inicial puede demorar varios segundos." }
    else { $critical += "Prefill lento ($pp t/s media < 100 t/s): cuello de botella fuerte en lectura de codigo." }

    if ($ctxNum -ge 131072) { $good += "Contexto amplio ($(Format-CtxShort $c.ctx)): soporta multiples archivos y trazas largas sin truncar." }
    else { $improve += "Contexto limitado ($(Format-CtxShort $c.ctx)): insuficiente para repositorios grandes." }

    if ($row.logErrors -and $row.logErrors.Count -gt 0) {
        $critical += "Errores detectados en el log del servidor: " + ($row.logErrors -join " | ")
    }

    if ($c.mtp -ne "1" -and $tg -lt 65) {
        $improve += "Probar activar MTP (si el quant lo soporta) para subir el decode."
    }
    if ($c.ub -eq "Default" -or [int]$c.ub -lt 1024) {
        $improve += "Probar uBatch = 1024 para acelerar prefill en RTX 5080."
    }
    if ($c.nCpuMoe -and [int]$c.nCpuMoe -gt 10) {
        $improve += "Si sobra VRAM, bajar --n-cpu-moe (ej. de $($c.nCpuMoe) a 10 o 12) mejora tanto prefill como decode."
    }

    $largeProjVerdict = if ($st -eq "OK" -and $ctxNum -ge 131072 -and $tg -ge 50 -and $pp -ge 180) {
        "APTO PARA PROYECTOS GRANDES: combina contexto >=128K, decode fluido (>=50 t/s), prefill rapido y generacion limpia sin errores."
    } elseif ($st -eq "OK" -and $ctxNum -ge 131072 -and $tg -ge 45) {
        "APTO CON RESERVAS: el codigo one-shot es estable y el decode es bueno ($tg t/s), pero el prefill ($pp t/s) puede notarse al inyectar bases de codigo extensas."
    } else {
        "NO RECOMENDADO PARA PROYECTOS GRANDES: requiere corregir estabilidad ($st), ampliar contexto o mejorar velocidad (PP=$pp / TG=$tg t/s)."
    }

    return [ordered]@{
        id               = $row.id
        status           = $st
        good             = $good
        critical         = $critical
        improve          = $improve
        largeProjVerdict = $largeProjVerdict
    }
}

function Invoke-BenchmarkRun {
    param(
        $cfg,
        [scriptblock]$OnLog = { param($m) Write-Output $m },
        [scriptblock]$OnProgress = { param($p) }
    )
    $modelKey = $cfg.modelPath
    if (-not $modelKey -or -not (Test-Path $modelKey)) {
        & $OnLog "[ERROR] Modelo no encontrado: $modelKey"
        return $null
    }

    $runId = [guid]::NewGuid().ToString("N").Substring(0, 8)
    $rPaths = Get-RunPaths $cfg $runId
    $runDir = $rPaths.runDir
    $runHtml = $rPaths.htmlPath
    $runLog = $rPaths.logPath
    $srvLog = $rPaths.srvLogPath
    $runReport = $rPaths.reportPath
    $runMeta = $rPaths.metaPath
    $runLogsList = New-Object System.Collections.Generic.List[string]
    $addRunLog = {
        param($msg)
        $line = "[$(Get-Date -Format 'HH:mm:ss')] $msg"
        $runLogsList.Add($line)
        & $OnLog $msg
    }

    if ($MockRun) {
        & $OnProgress 20
        & $addRunLog "[MOCK] Simulando ejecucion de benchmark ($runId)..."
        Start-Sleep -Milliseconds 300
        "<!DOCTYPE html><html><head><title>Voxel Punk Mock</title></head><body><h1>⚡ VOXEL PUNK LIVE MOSHPIT | 140 BPM | FPS</h1><script>console.log('ok');</script></body></html>" | Out-File $runHtml -Encoding utf8 -Force
        "llama-server mock log ok" | Out-File $runLog -Encoding utf8 -Force
        $chk = Test-BenchResultStatus $runHtml 2400 16384 $runLog
        & $OnProgress 100
        $entry = [ordered]@{
            id           = $runId
            timestamp    = (Get-Date -Format "yyyy-MM-dd HH:mm:ss")
            status       = $chk.Status
            jsOk         = $chk.JsOk
            logErrors    = $chk.LogErrors
            config       = $cfg
            ppMax        = 965.6
            ppMean       = 920.4
            tgMax        = 69.1
            tgMean       = 64.8
            promptTokens = 820
            genTokens    = 2400
            elapsedSec   = 37.9
            web3dOk      = $chk.Web3DOk
            annotation   = ""
            runDir       = $runDir
            htmlPath     = $runHtml
            logPath      = $runLog
            reportPath   = $runReport
        }
        $modelRows = Save-UniqueBenchEntry $modelKey $entry
        $entry | ConvertTo-Json -Depth 6 | Out-File $runMeta -Encoding utf8 -Force
        (Get-AutomatedAnalysis $entry $modelRows) | ConvertTo-Json -Depth 6 | Out-File $runReport -Encoding utf8 -Force
        return $entry
    }

    $hw = Get-HardwareSnapshot
    $guardMsg = Test-SafetyGuard $cfg $hw
    if ($guardMsg -and -not $MockRun) {
        & $addRunLog "[ERROR] $guardMsg"
        return $null
    }

    $exe = Get-ServerExe
    if (-not $exe) {
        & $addRunLog "[ERROR] No se encontro llama-server.exe."
        return $null
    }

    & $OnProgress 5
    & $addRunLog "[1/4] Cerrando instancias previas de llama-server.exe..."
    Get-Process -Name "llama-server" -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
    Start-Sleep -Seconds 2

    $argStr = Build-ServerArgs $cfg
    & $addRunLog "[2/4] Iniciando llama-server.exe (ID=$runId)..."
    & $addRunLog "      $exe $argStr"
    & $OnProgress 15

    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = "powershell.exe"
    $psi.Arguments = "-NoProfile -Command `"& '$exe' $argStr 2>&1 | Tee-Object -FilePath '$srvLog'`""
    $psi.WorkingDirectory = (Split-Path $exe -Parent)
    $psi.UseShellExecute = $true
    $psi.CreateNoWindow = $false
    $srvProc = [System.Diagnostics.Process]::Start($psi)

    try {
        $ready = $false
        $deadline = (Get-Date).AddSeconds(180)
        $waitTick = 0
        while ((Get-Date) -lt $deadline) {
            if ($srvProc.HasExited) {
                & $addRunLog "[ERROR] llama-server.exe salio prematuramente (exit $($srvProc.ExitCode))."
                return $null
            }
            try {
                $resp = Invoke-RestMethod -Uri "http://127.0.0.1:$PORT/health" -TimeoutSec 3 -ErrorAction Stop
                if ($resp.status -eq "ok") { $ready = $true; break }
            } catch {}
            $waitTick++
            if ($waitTick % 3 -eq 0) {
                & $addRunLog "      Esperando que el modelo termine de cargar en VRAM ($($waitTick * 2)s)..."
            }
            Start-Sleep -Seconds 2
        }
        if (-not $ready) {
            & $addRunLog "[ERROR] Timeout esperando /health de llama-server."
            return $null
        }

        & $OnProgress 35
        & $addRunLog "[3/4] Servidor listo. Enviando prompt de benchmark (Three.js Voxel Punk)..."
        $promptText = (Get-Content $PROMPT_FILE -Raw) -replace '\{\{BENCHMARK_OUT_PATH\}\}', $runHtml

        $bodyObj = @{
            model             = "benchmark-model"
            messages          = @(@{ role = "user"; content = $promptText })
            stream            = $true
            timings_per_token = $true
            max_tokens        = 16384
        }
        $bodyJson = $bodyObj | ConvertTo-Json -Depth 5
        $bytes = [System.Text.Encoding]::UTF8.GetBytes($bodyJson)

        $req = [System.Net.HttpWebRequest]::Create("http://127.0.0.1:$PORT/v1/chat/completions")
        $req.Method = "POST"
        $req.ContentType = "application/json"
        $req.Timeout = 600000
        $req.ReadWriteTimeout = 600000
        $reqStream = $req.GetRequestStream()
        $reqStream.Write($bytes, 0, $bytes.Length)
        $reqStream.Close()

        $respStream = $req.GetResponse().GetResponseStream()
        $sr = New-Object System.IO.StreamReader($respStream, [System.Text.Encoding]::UTF8)

        $sb = New-Object System.Text.StringBuilder
        $ppSamples = New-Object System.Collections.Generic.List[double]
        $tgSamples = New-Object System.Collections.Generic.List[double]
        $finalPP = 0.0; $finalTG = 0.0; $promptTok = 0; $genTok = 0
        $sw = [System.Diagnostics.Stopwatch]::StartNew()
        $lastTick = 0.0
        $chunkTokens = 0

        while (-not $sr.EndOfStream) {
            $line = $sr.ReadLine()
            if (-not $line -or -not $line.StartsWith("data: ")) { continue }
            $payload = $line.Substring(6).Trim()
            if ($payload -eq "[DONE]") { break }
            try {
                $obj = $payload | ConvertFrom-Json
                if ($obj.choices -and $obj.choices[0].delta -and $obj.choices[0].delta.content) {
                    $null = $sb.Append($obj.choices[0].delta.content)
                    $chunkTokens++
                    $now = $sw.Elapsed.TotalSeconds
                    $dt = $now - $lastTick
                    if ($dt -ge 0.25 -and $chunkTokens -gt 0) {
                        $instTg = $chunkTokens / $dt
                        if ($instTg -gt 0.5 -and $instTg -lt 1000) { $tgSamples.Add($instTg) }
                        $lastTick = $now
                        $chunkTokens = 0
                        $pct = [Math]::Min(90, 35 + [int]($sb.Length / 350))
                        & $OnProgress $pct
                    }
                }
                if ($obj.timings) {
                    if ($obj.timings.prompt_per_second) {
                        $finalPP = [double]$obj.timings.prompt_per_second
                        $ppSamples.Add($finalPP)
                    }
                    if ($obj.timings.predicted_per_second) {
                        $finalTG = [double]$obj.timings.predicted_per_second
                        $tgSamples.Add($finalTG)
                    }
                    if ($obj.timings.prompt_n) { $promptTok = [int]$obj.timings.prompt_n }
                    if ($obj.timings.predicted_n) { $genTok = [int]$obj.timings.predicted_n }
                }
            } catch {}
        }
        $sw.Stop()
        $sr.Close()

        $fullText = $sb.ToString()
        $htmlContent = $fullText
        if ($fullText -match '(?s)```html\s*(<!DOCTYPE html>.*?</html>|<html.*?</html>)\s*```') {
            $htmlContent = $Matches[1]
        } elseif ($fullText -match '(?s)(<!DOCTYPE html>.*?</html>|<html.*?</html>)') {
            $htmlContent = $Matches[1]
        }
        $htmlContent | Out-File $runHtml -Encoding utf8 -Force

        $ppMean = if ($finalPP -gt 0) { [math]::Round($finalPP, 1) } elseif ($ppSamples.Count -gt 0) { [math]::Round(($ppSamples | Measure-Object -Average).Average, 1) } else { 0.0 }
        $ppMax = if ($ppSamples.Count -gt 0) { [math]::Round(($ppSamples | Measure-Object -Maximum).Maximum, 1) } else { $ppMean }
        $tgMean = if ($finalTG -gt 0) { [math]::Round($finalTG, 1) } elseif ($tgSamples.Count -gt 0) { [math]::Round(($tgSamples | Measure-Object -Average).Average, 1) } else { 0.0 }
        $tgMax = if ($tgSamples.Count -gt 0) { [math]::Round(($tgSamples | Measure-Object -Maximum).Maximum, 1) } else { $tgMean }

        & $OnProgress 95
        & $addRunLog "[4/4] Benchmark finalizado: PP Max=$ppMax / Media=$ppMean t/s | TG Max=$tgMax / Media=$tgMean t/s | HTML=$runHtml"

        $merged = @("=== BENCHMARK RUNNER LOG ($runId) ===") + @($runLogsList)
        if (Test-Path $srvLog) {
            $merged += @("", "=== LLAMA-SERVER STDOUT/STDERR ===") + @(Get-Content $srvLog -ErrorAction SilentlyContinue)
            Remove-Item $srvLog -Force -ErrorAction SilentlyContinue
        }
        $merged | Out-File $runLog -Encoding utf8 -Force
        $chk = Test-BenchResultStatus $runHtml $genTok 16384 $runLog

        $entry = [ordered]@{
            id           = $runId
            timestamp    = (Get-Date -Format "yyyy-MM-dd HH:mm:ss")
            status       = $chk.Status
            jsOk         = $chk.JsOk
            logErrors    = $chk.LogErrors
            config       = $cfg
            ppMax        = $ppMax
            ppMean       = $ppMean
            tgMax        = $tgMax
            tgMean       = $tgMean
            promptTokens = $promptTok
            genTokens    = $genTok
            elapsedSec   = [math]::Round($sw.Elapsed.TotalSeconds, 1)
            web3dOk      = $chk.Web3DOk
            hw           = $hw
            annotation   = ""
            runDir       = $runDir
            htmlPath     = $runHtml
            logPath      = $runLog
            reportPath   = $runReport
        }
        $modelRows = Save-UniqueBenchEntry $modelKey $entry
        $entry | ConvertTo-Json -Depth 6 | Out-File $runMeta -Encoding utf8 -Force
        (Get-AutomatedAnalysis $entry $modelRows) | ConvertTo-Json -Depth 6 | Out-File $runReport -Encoding utf8 -Force
        & $OnProgress 100
        return $entry
    }
    finally {
        Get-Process -Name "llama-server" -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
        if ($srvProc -and -not $srvProc.HasExited) {
            Stop-Process -Id $srvProc.Id -Force -ErrorAction SilentlyContinue
        }
    }
}

# ── Modo CLI ──
if ($CliList) {
    $rows = Get-SortedBenchmarks $ModelPath
    $rows | ConvertTo-Json -Depth 8
    exit 0
}
if ($CliAnnotateId) {
    $data = Load-BenchData
    $updated = $false
    foreach ($k in @($data.Keys)) {
        for ($i = 0; $i -lt $data[$k].Count; $i++) {
            if ($data[$k][$i].id -eq $CliAnnotateId) {
                $data[$k][$i].annotation = $Note
                $updated = $true
            }
        }
    }
    if ($updated) { Save-BenchData $data; "ANNOTATED_OK: $CliAnnotateId"; exit 0 }
    else { Write-Error "ID no encontrado: $CliAnnotateId"; exit 1 }
}
if ($CliSetId) {
    $data = Load-BenchData
    foreach ($k in @($data.Keys)) {
        foreach ($r in $data[$k]) {
            if ($r.id -eq $CliSetId) {
                $r.config | ConvertTo-Json -Depth 6
                exit 0
            }
        }
    }
    Write-Error "ID no encontrado: $CliSetId"; exit 1
}
function Invoke-ProBenchmark {
    param(
        [string]$Mode,
        $cfg,
        [scriptblock]$OnLog = { param($m) Write-Output $m }
    )
    $hw = Get-HardwareSnapshot
    $guard = Test-SafetyGuard $cfg $hw
    if ($guard -and $Mode -ne "verifyhtml") {
        & $OnLog "[ERROR] $guard"
        return $null
    }
    if ($Mode -eq "verifyhtml") {
        $data = Load-BenchData
        $verifier = Join-Path $CUSTOM_DIR "verify_html_headless.js"
        if (-not (Test-Path $verifier)) { & $OnLog "[ERROR] No existe verify_html_headless.js"; return $null }
        $mKey = $cfg.modelPath
        if (-not $data.ContainsKey($mKey)) { & $OnLog "[INFO] No hay corridas para este modelo."; return $null }
        for ($i = 0; $i -lt $data[$mKey].Count; $i++) {
            $r = $data[$mKey][$i]
            if ($r.htmlPath -and (Test-Path $r.htmlPath)) {
                $vRaw = (& node $verifier $r.htmlPath 2>$null | Select-Object -Last 1)
                if ($vRaw) {
                    $vObj = $vRaw | ConvertFrom-Json
                    $data[$mKey][$i] | Add-Member -NotePropertyName "web3dOk" -NotePropertyValue ([bool]$vObj.ok) -Force
                    if (-not $vObj.ok) {
                        $data[$mKey][$i] | Add-Member -NotePropertyName "status" -NotePropertyValue "WEB_ERROR" -Force
                        & $OnLog "[$($r.id)] Web/3D=NO -> $($vObj.errors -join ' | ')"
                    } else {
                        if ($data[$mKey][$i].status -eq "WEB_ERROR") { $data[$mKey][$i].status = "OK" }
                        & $OnLog "[$($r.id)] Web/3D=SI (Canvas $($vObj.w)x$($vObj.h), nonBlack=$($vObj.nonBlack))"
                    }
                }
            }
        }
        Save-BenchData $data
        return @{ ok = $true; mode = "verifyhtml" }
    }

    if ($Mode -eq "autosweep") {
        $benchExe = Join-Path (Split-Path (Get-ServerExe) -Parent) "llama-bench.exe"
        if (-not (Test-Path $benchExe)) { & $OnLog "[ERROR] No se encontro llama-bench.exe junto a llama-server.exe"; return $null }
        & $OnLog "[AUTO-SWEEP] Ejecutando barrido seguro con llama-bench.exe (pp512, tg128)..."
        $ubList = "512,1024"
        $nglVal = if ($cfg.ngl) { $cfg.ngl } else { "99" }
        $faVal = "1"
        $ctkVal = if ($cfg.kv) { $cfg.kv } else { "q4_0" }
        $argsSweep = @("-m", "`"$($cfg.modelPath)`"", "-p", "512", "-n", "128", "-ngl", $nglVal, "-fa", $faVal, "-ctk", $ctkVal, "-ctv", $ctkVal, "-ub", $ubList)
        if ($cfg.nCpuMoe) { $argsSweep += @("-ncmoe", $cfg.nCpuMoe) }
        & $OnLog "CMD: $benchExe $($argsSweep -join ' ')"
        $out = (& $benchExe @argsSweep 2>&1 | Out-String)
        & $OnLog $out
        return @{ ok = $true; mode = "autosweep"; output = $out }
    }

    if ($Mode -in @("longctx", "ttft")) {
        $exe = Get-ServerExe
        if (-not $exe) { & $OnLog "[ERROR] No se encontro llama-server.exe"; return $null }
        Get-Process -Name "llama-server" -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
        Start-Sleep -Seconds 2
        $argStr = Build-ServerArgs $cfg
        & $OnLog "[$Mode] Iniciando llama-server.exe..."
        $psi = New-Object System.Diagnostics.ProcessStartInfo
        $psi.FileName = $exe; $psi.Arguments = $argStr; $psi.WorkingDirectory = (Split-Path $exe -Parent)
        $psi.UseShellExecute = $true; $psi.CreateNoWindow = $false
        $srvProc = [System.Diagnostics.Process]::Start($psi)
        try {
            $ready = $false; $deadline = (Get-Date).AddSeconds(180)
            while ((Get-Date) -lt $deadline) {
                if ($srvProc.HasExited) { & $OnLog "[ERROR] llama-server salio (exit $($srvProc.ExitCode))"; return $null }
                try { $r = Invoke-RestMethod -Uri "http://127.0.0.1:$PORT/health" -TimeoutSec 2 -ErrorAction Stop; if ($r.status -eq "ok") { $ready = $true; break } } catch {}
                Start-Sleep -Seconds 2
            }
            if (-not $ready) { & $OnLog "[ERROR] Timeout /health"; return $null }

            $latList = New-Object System.Collections.Generic.List[double]
            $runs = if ($Mode -eq "ttft") { 3 } else { 1 }
            $promptPayload = if ($Mode -eq "longctx") {
                ("function step(i){ return i*2; } // filler code block for long context prefill test`n" * 1800) + "`nSummarize the pattern in 10 words."
            } else {
                "Write a 60-word TypeScript function to debounce promises cleanly."
            }
            $peakVram = 0
            for ($k = 1; $k -le $runs; $k++) {
                $sw = [System.Diagnostics.Stopwatch]::StartNew()
                $body = @{ model="pro"; messages=@(@{role="user";content=$promptPayload}); max_tokens=128; stream=$false } | ConvertTo-Json -Depth 4
                $resp = Invoke-RestMethod -Uri "http://127.0.0.1:$PORT/v1/chat/completions" -Method Post -ContentType "application/json" -Body $body -TimeoutSec 300
                $sw.Stop()
                $nvNow = (& nvidia-smi --query-gpu=memory.used --format=csv,noheader,nounits 2>$null | Select-Object -First 1)
                if ($nvNow -match "^\d+$" -and [int]$nvNow -gt $peakVram) { $peakVram = [int]$nvNow }
                $ppS = if ($resp.timings.prompt_per_second) { [math]::Round([double]$resp.timings.prompt_per_second, 1) } else { 0 }
                $tgS = if ($resp.timings.predicted_per_second) { [math]::Round([double]$resp.timings.predicted_per_second, 1) } else { 0 }
                $pN = $resp.timings.prompt_n
                $latMs = [math]::Round($sw.Elapsed.TotalMilliseconds, 0)
                $latList.Add($latMs)
                & $OnLog "  Pass ${k}/${runs}: prompt_n=$pN | PP=$ppS t/s | TG=$tgS t/s | Total=${latMs}ms | VRAM=${peakVram}MiB"
            }
            $sortedLat = @($latList | Sort-Object)
            $p50 = $sortedLat[[int][math]::Floor(($sortedLat.Count - 1) * 0.5)]
            $p95 = $sortedLat[[int][math]::Floor(($sortedLat.Count - 1) * 0.95)]
            & $OnLog "[RESUMEN $Mode] P50=${p50}ms | P95=${p95}ms | PeakVRAM=${peakVram}MiB"
            return @{ ok = $true; mode = $Mode; p50 = $p50; p95 = $p95; peakVram = $peakVram }
        }
        finally {
            Get-Process -Name "llama-server" -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
            if ($srvProc -and -not $srvProc.HasExited) { Stop-Process -Id $srvProc.Id -Force -ErrorAction SilentlyContinue }
        }
    }
    return $null
}

if ($ProMode) {
    if (-not $ConfigJson) { Write-Error "ProMode requiere -ConfigJson"; exit 1 }
    $cfgObj = if (Test-Path $ConfigJson) { Get-Content $ConfigJson -Raw | ConvertFrom-Json } else { $ConfigJson | ConvertFrom-Json }
    $out = Invoke-ProBenchmark -Mode $ProMode -cfg $cfgObj -OnLog { param($m) Write-Output $m }
    if ($out) { exit 0 } else { exit 1 }
}

if ($CliAnalyzeId) {
    $data = Load-BenchData
    foreach ($k in @($data.Keys)) {
        foreach ($r in $data[$k]) {
            if ($r.id -eq $CliAnalyzeId) {
                $rep = Get-AutomatedAnalysis $r $data[$k]
                $rep | ConvertTo-Json -Depth 6
                exit 0
            }
        }
    }
    Write-Error "ID no encontrado: $CliAnalyzeId"; exit 1
}
if ($CliExportBatId) {
    $data = Load-BenchData
    foreach ($k in @($data.Keys)) {
        foreach ($r in $data[$k]) {
            if ($r.id -eq $CliExportBatId) {
                $outBat = Export-BenchmarkBat $r
                "EXPORTED_BAT: $outBat"
                exit 0
            }
        }
    }
    Write-Error "ID no encontrado: $CliExportBatId"; exit 1
}
if ($CliRun) {
    if (-not $ConfigJson) { Write-Error "CliRun requiere -ConfigJson"; exit 1 }
    $cfgObj = if (Test-Path $ConfigJson) { Get-Content $ConfigJson -Raw | ConvertFrom-Json } else { $ConfigJson | ConvertFrom-Json }
    if ($MockRun -or -not $OutSetFile) {
        $res = Invoke-BenchmarkRun -cfg $cfgObj -OnLog { param($m) }
        if ($res) { $res | ConvertTo-Json -Depth 6; exit 0 } else { exit 1 }
    } else {
        $res = Invoke-BenchmarkRun -cfg $cfgObj -OnLog {
            param($m)
            "[LOG] $m" | Out-File $OutSetFile -Append -Encoding utf8
        } -OnProgress {
            param($p)
            "[PROGRESS:$p]" | Out-File $OutSetFile -Append -Encoding utf8
        }
        if ($res) {
            "[DONE]" | Out-File $OutSetFile -Append -Encoding utf8
            exit 0
        } else {
            "[FAILED]" | Out-File $OutSetFile -Append -Encoding utf8
            exit 1
        }
    }
}

# ── Modo GUI Pantalla Completa (WinForms) ──
Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
[System.Windows.Forms.Application]::EnableVisualStyles()

$script:ACTIVE_CFG = $null
$script:ACTIVE_ID = ""
if ($ConfigJson) {
    $script:ACTIVE_CFG = if (Test-Path $ConfigJson) { Get-Content $ConfigJson -Raw | ConvertFrom-Json } else { $ConfigJson | ConvertFrom-Json }
    if (-not $ModelPath -and $script:ACTIVE_CFG.modelPath) { $ModelPath = $script:ACTIVE_CFG.modelPath }
}
$en = ($Lang -eq "en")

$bForm = New-Object Windows.Forms.Form
$bForm.Text = if ($en) { "Blackwell Benchmark Suite — Full Screen (Portable)" } else { "Suite de Benchmarking Blackwell — Pantalla Completa (Portable)" }
$bForm.ClientSize = New-Object Drawing.Size(1280, 720)
$bForm.WindowState = "Maximized"
$bForm.BackColor = [Drawing.Color]::FromArgb(18, 18, 22)
$bForm.ForeColor = [Drawing.Color]::White
$bForm.Font = New-Object Drawing.Font("Segoe UI", 9.5)

$lblTitle = New-Object Windows.Forms.Label
$lblTitle.Location = New-Object Drawing.Point(20, 14); $lblTitle.Size = New-Object Drawing.Size(900, 26); $lblTitle.Anchor = "Top,Left,Right"
$lblTitle.Font = New-Object Drawing.Font("Segoe UI", 13, [Drawing.FontStyle]::Bold); $lblTitle.ForeColor = [Drawing.Color]::Cyan
$mName = if ($ModelPath) { Split-Path $ModelPath -Leaf } else { "N/A" }
$lblTitle.Text = if ($en) { "BENCHMARK: $mName" } else { "BENCHMARK: $mName" }
$bForm.Controls.Add($lblTitle)

$lblActiveCfg = New-Object Windows.Forms.Label
$lblActiveCfg.Location = New-Object Drawing.Point(20, 44); $lblActiveCfg.Size = New-Object Drawing.Size(960, 22); $lblActiveCfg.Anchor = "Top,Left,Right"
$lblActiveCfg.ForeColor = [Drawing.Color]::LightGoldenrodYellow; $lblActiveCfg.Font = New-Object Drawing.Font("Consolas", 9)
if ($script:ACTIVE_CFG) {
    $c = $script:ACTIVE_CFG
    $lblActiveCfg.Text = "Config activa: ctx=$(Format-CtxShort $c.ctx) | ngl=$($c.ngl) | ub=$($c.ub) | mtp=$($c.mtp) | moe=$($c.nCpuMoe) | kv=$($c.kv) | temp=$($c.temp) | reas=$($c.reasoningBudget)"
}
$bForm.Controls.Add($lblActiveCfg)

$btnRun = New-Object Windows.Forms.Button
$btnRun.Text = if ($en) { "RUN BENCHMARK" } else { "EJECUTAR BENCHMARK" }
$btnRun.Location = New-Object Drawing.Point(20, 74); $btnRun.Size = New-Object Drawing.Size(155, 38)
$btnRun.BackColor = [Drawing.Color]::LimeGreen; $btnRun.ForeColor = [Drawing.Color]::Black; $btnRun.FlatStyle = "Flat"
$btnRun.Font = New-Object Drawing.Font("Segoe UI", 9, [Drawing.FontStyle]::Bold)
$bForm.Controls.Add($btnRun)

$btnProBench = New-Object Windows.Forms.Button
$btnProBench.Text = if ($en) { "Pro Benchmarks ▾" } else { "Benchmarks Pro ▾" }
$btnProBench.Location = New-Object Drawing.Point(181, 74); $btnProBench.Size = New-Object Drawing.Size(135, 38)
$btnProBench.BackColor = [Drawing.Color]::FromArgb(100, 45, 130); $btnProBench.ForeColor = [Drawing.Color]::White; $btnProBench.FlatStyle = "Flat"
$btnProBench.Font = New-Object Drawing.Font("Segoe UI", 9, [Drawing.FontStyle]::Bold)
$bForm.Controls.Add($btnProBench)

$btnRowHtml = New-Object Windows.Forms.Button
$btnRowHtml.Text = if ($en) { "Open HTML" } else { "Abrir HTML" }
$btnRowHtml.Location = New-Object Drawing.Point(322, 74); $btnRowHtml.Size = New-Object Drawing.Size(90, 38)
$btnRowHtml.BackColor = [Drawing.Color]::FromArgb(40, 80, 120); $btnRowHtml.ForeColor = [Drawing.Color]::White; $btnRowHtml.FlatStyle = "Flat"
$btnRowHtml.Font = New-Object Drawing.Font("Segoe UI", 9, [Drawing.FontStyle]::Bold)
$bForm.Controls.Add($btnRowHtml)

$btnRowLogs = New-Object Windows.Forms.Button
$btnRowLogs.Text = if ($en) { "Logs / Copy" } else { "Logs / Copiar" }
$btnRowLogs.Location = New-Object Drawing.Point(418, 74); $btnRowLogs.Size = New-Object Drawing.Size(98, 38)
$btnRowLogs.BackColor = [Drawing.Color]::FromArgb(55, 70, 85); $btnRowLogs.ForeColor = [Drawing.Color]::White; $btnRowLogs.FlatStyle = "Flat"
$btnRowLogs.Font = New-Object Drawing.Font("Segoe UI", 9, [Drawing.FontStyle]::Bold)
$bForm.Controls.Add($btnRowLogs)

$btnRowAnalyze = New-Object Windows.Forms.Button
$btnRowAnalyze.Text = if ($en) { "Auto Report" } else { "Analisis / Graficos" }
$btnRowAnalyze.Location = New-Object Drawing.Point(522, 74); $btnRowAnalyze.Size = New-Object Drawing.Size(122, 38)
$btnRowAnalyze.BackColor = [Drawing.Color]::FromArgb(20, 105, 95); $btnRowAnalyze.ForeColor = [Drawing.Color]::White; $btnRowAnalyze.FlatStyle = "Flat"
$btnRowAnalyze.Font = New-Object Drawing.Font("Segoe UI", 9, [Drawing.FontStyle]::Bold)
$bForm.Controls.Add($btnRowAnalyze)

$btnExportBat = New-Object Windows.Forms.Button
$btnExportBat.Text = if ($en) { "Export .BAT" } else { "Exportar .BAT" }
$btnExportBat.Location = New-Object Drawing.Point(650, 74); $btnExportBat.Size = New-Object Drawing.Size(112, 38)
$btnExportBat.BackColor = [Drawing.Color]::FromArgb(45, 95, 145); $btnExportBat.ForeColor = [Drawing.Color]::White; $btnExportBat.FlatStyle = "Flat"
$btnExportBat.Font = New-Object Drawing.Font("Segoe UI", 9, [Drawing.FontStyle]::Bold)
$bForm.Controls.Add($btnExportBat)

$btnSet = New-Object Windows.Forms.Button
$btnSet.Text = if ($en) { "SET" } else { "SET (APLICAR)" }
$btnSet.Location = New-Object Drawing.Point(768, 74); $btnSet.Size = New-Object Drawing.Size(112, 38)
$btnSet.BackColor = [Drawing.Color]::Gold; $btnSet.ForeColor = [Drawing.Color]::Black; $btnSet.FlatStyle = "Flat"
$btnSet.Font = New-Object Drawing.Font("Segoe UI", 9, [Drawing.FontStyle]::Bold)
$bForm.Controls.Add($btnSet)

$btnResetB = New-Object Windows.Forms.Button
$btnResetB.Text = "RESET SETTINGS"
$btnResetB.Location = New-Object Drawing.Point(886, 74); $btnResetB.Size = New-Object Drawing.Size(122, 38)
$btnResetB.BackColor = [Drawing.Color]::FromArgb(80, 60, 110); $btnResetB.ForeColor = [Drawing.Color]::White; $btnResetB.FlatStyle = "Flat"
$btnResetB.Font = New-Object Drawing.Font("Segoe UI", 8.5, [Drawing.FontStyle]::Bold)
$bForm.Controls.Add($btnResetB)

$btnCancelB = New-Object Windows.Forms.Button
$btnCancelB.Text = if ($en) { "CANCEL" } else { "CANCELAR" }
$btnCancelB.Location = New-Object Drawing.Point(1014, 74); $btnCancelB.Size = New-Object Drawing.Size(90, 38)
$btnCancelB.BackColor = [Drawing.Color]::FromArgb(140, 35, 35); $btnCancelB.ForeColor = [Drawing.Color]::White; $btnCancelB.FlatStyle = "Flat"
$btnCancelB.Font = New-Object Drawing.Font("Segoe UI", 9, [Drawing.FontStyle]::Bold)
$btnCancelB.Enabled = $false
$bForm.Controls.Add($btnCancelB)

$btnCloseB = New-Object Windows.Forms.Button
$btnCloseB.Text = if ($en) { "Close" } else { "Cerrar" }
$btnCloseB.Location = New-Object Drawing.Point(1110, 74); $btnCloseB.Size = New-Object Drawing.Size(78, 38)
$btnCloseB.BackColor = [Drawing.Color]::FromArgb(65, 65, 70); $btnCloseB.ForeColor = [Drawing.Color]::White; $btnCloseB.FlatStyle = "Flat"
$btnCloseB.Add_Click({ $bForm.Close() })
$bForm.Controls.Add($btnCloseB)

$dgvB = New-Object Windows.Forms.DataGridView
$dgvB.Location = New-Object Drawing.Point(20, 124); $dgvB.Size = New-Object Drawing.Size(1240, 320); $dgvB.Anchor = "Top,Bottom,Left,Right"
$dgvB.BackgroundColor = [Drawing.Color]::FromArgb(28, 28, 32); $dgvB.BorderStyle = "None"
$dgvB.CellBorderStyle = "SingleHorizontal"; $dgvB.GridColor = [Drawing.Color]::FromArgb(55, 55, 60)
$dgvB.ColumnHeadersDefaultCellStyle.BackColor = [Drawing.Color]::FromArgb(42, 42, 48)
$dgvB.ColumnHeadersDefaultCellStyle.ForeColor = [Drawing.Color]::Cyan
$dgvB.ColumnHeadersDefaultCellStyle.Font = New-Object Drawing.Font("Segoe UI", 9, [Drawing.FontStyle]::Bold)
$dgvB.EnableHeadersVisualStyles = $false
$dgvB.DefaultCellStyle.ForeColor = [Drawing.Color]::White
$dgvB.DefaultCellStyle.SelectionBackColor = [Drawing.Color]::FromArgb(0, 120, 215)
$dgvB.RowTemplate.Height = 30; $dgvB.RowHeadersVisible = $false; $dgvB.AllowUserToAddRows = $false; $dgvB.ReadOnly = $true
$dgvB.SelectionMode = "FullRowSelect"; $dgvB.MultiSelect = $false; $dgvB.ShowCellToolTips = $true

$cols = @("ID (Copiar)","Activo","Cal","Estado","Web/3D","Tiempo","Modelo","MTP","CTX","uB","Temp","MMProj","Reas.Bud","Reas.Eff","NGL","MoE","PP Max","PP Med","TG Max","TG Med","Anotacion")
$dgvB.ColumnCount = $cols.Count
for ($i = 0; $i -lt $cols.Count; $i++) { $dgvB.Columns[$i].Name = $cols[$i] }
$dgvB.Columns[0].Width = 76; $dgvB.Columns[1].Width = 74; $dgvB.Columns[2].Width = 36; $dgvB.Columns[3].Width = 80; $dgvB.Columns[4].Width = 84; $dgvB.Columns[5].Width = 66
$dgvB.Columns[6].Width = 170; $dgvB.Columns[7].Width = 76; $dgvB.Columns[8].Width = 48; $dgvB.Columns[9].Width = 48
$dgvB.Columns[10].Width = 42; $dgvB.Columns[11].Width = 52; $dgvB.Columns[12].Width = 66; $dgvB.Columns[13].Width = 62
$dgvB.Columns[14].Width = 40; $dgvB.Columns[15].Width = 78; $dgvB.Columns[16].Width = 56; $dgvB.Columns[17].Width = 56
$dgvB.Columns[18].Width = 56; $dgvB.Columns[19].Width = 56; $dgvB.Columns[20].Width = 150
$bForm.Controls.Add($dgvB)

$script:CURRENT_ROWS = @()
function Refresh-BenchGrid {
    $dgvB.Rows.Clear()
    $script:CURRENT_ROWS = Get-SortedBenchmarks $ModelPath
    $activeFp = if ($script:ACTIVE_CFG) { Get-ConfigFingerprint $script:ACTIVE_CFG } else { "" }
    $matchedActive = $false
    foreach ($r in $script:CURRENT_ROWS) {
        $c = $r.config
        $isActive = $false
        if (-not $matchedActive) {
            if ($script:ACTIVE_ID) {
                if ($r.id -eq $script:ACTIVE_ID) { $isActive = $true; $matchedActive = $true }
            } elseif ($activeFp -and ((Get-ConfigFingerprint $c) -eq $activeFp)) {
                $isActive = $true
                $matchedActive = $true
            }
        }
        $actTxt = if ($isActive) { "★ ACTIVO" } else { "" }
        $stTxt = if ($r.status) { $r.status } else { "OK" }
        $w3d = if ($null -ne $r.web3dOk) { [bool]$r.web3dOk } else { ($stTxt -eq "OK") }
        $webTxt = if ($w3d) { "SI (3D OK)" } else { "NO (Fallo)" }
        $timeTxt = Format-Duration $r.elapsedSec
        $mLeaf = Split-Path $c.modelPath -Leaf
        $mtpTxt = if ($c.mtp -eq "1") { "ON (n=$($c.draftMax))" } else { "OFF" }
        $ctxTxt = Format-CtxShort $c.ctx
        $ubTxt = if ($c.ub -eq "Default") { "512(bin)" } else { "$($c.ub)" }
        $mmTxt = if ($c.mmproj -eq "1") { "ON" } else { "OFF" }
        $rEff = if ($c.reasoningEffort) { $c.reasoningEffort } else { "auto" }
        $moeTxt = if ($c.nCpuMoe) { "--n-cpu-moe $($c.nCpuMoe)" } else { "OFF" }
        $idx = $dgvB.Rows.Add($r.id, $actTxt, "●", $stTxt, $webTxt, $timeTxt, $mLeaf, $mtpTxt, $ctxTxt, $ubTxt, $c.temp, $mmTxt, $c.reasoningBudget, $rEff, $c.ngl, $moeTxt, "$($r.ppMax)", "$($r.ppMean)", "$($r.tgMax)", "$($r.tgMean)", $r.annotation)
        $rowObj = $dgvB.Rows[$idx]
        $tg = [double]$r.tgMean; $pp = [double]$r.ppMean
        if (-not $w3d -or $stTxt -ne "OK" -or $tg -lt 30) {
            $bg = [Drawing.Color]::FromArgb(100, 22, 22)
            $dotColor = [Drawing.Color]::FromArgb(255, 70, 70)
        } elseif ($tg -ge 50 -and $pp -ge 200) {
            $bg = [Drawing.Color]::FromArgb(20, 72, 32)
            $dotColor = [Drawing.Color]::FromArgb(60, 235, 95)
        } elseif ($tg -ge 50) {
            $bg = [Drawing.Color]::FromArgb(62, 74, 18)
            $dotColor = [Drawing.Color]::FromArgb(175, 225, 50)
        } else {
            $bg = [Drawing.Color]::FromArgb(105, 58, 12)
            $dotColor = [Drawing.Color]::FromArgb(255, 165, 40)
        }
        $rowObj.DefaultCellStyle.BackColor = $bg
        $rowObj.Cells[0].Style.ForeColor = [Drawing.Color]::Cyan
        $rowObj.Cells[0].Style.Font = New-Object Drawing.Font("Consolas", 9, [Drawing.FontStyle]::Bold)
        if ($isActive) {
            $rowObj.Cells[1].Style.ForeColor = [Drawing.Color]::Gold
            $rowObj.Cells[1].Style.Font = New-Object Drawing.Font("Segoe UI", 8.5, [Drawing.FontStyle]::Bold)
            $rowObj.Cells[1].Style.Alignment = "MiddleCenter"
        }
        $rowObj.Cells[2].Style.ForeColor = $dotColor
        $rowObj.Cells[2].Style.Font = New-Object Drawing.Font("Segoe UI", 12, [Drawing.FontStyle]::Bold)
        $rowObj.Cells[2].Style.Alignment = "MiddleCenter"
        $tip = Get-FullTooltip $r
        foreach ($cell in $rowObj.Cells) { $cell.ToolTipText = $tip }
    }
}
Refresh-BenchGrid

$lblNote = New-Object Windows.Forms.Label
$lblNote.Text = if ($en) { "Annotation:" } else { "Anotacion:" }
$lblNote.Location = New-Object Drawing.Point(20, 456); $lblNote.AutoSize = $true; $lblNote.Anchor = "Bottom,Left"
$bForm.Controls.Add($lblNote)

$txtNote = New-Object Windows.Forms.TextBox
$txtNote.Location = New-Object Drawing.Point(110, 453); $txtNote.Size = New-Object Drawing.Size(600, 26); $txtNote.Anchor = "Bottom,Left"
$txtNote.BackColor = [Drawing.Color]::FromArgb(40, 40, 45); $txtNote.ForeColor = [Drawing.Color]::White
$bForm.Controls.Add($txtNote)

$btnSaveNote = New-Object Windows.Forms.Button
$btnSaveNote.Text = if ($en) { "Save Annotation" } else { "Guardar Anotacion" }
$btnSaveNote.Location = New-Object Drawing.Point(720, 451); $btnSaveNote.Size = New-Object Drawing.Size(160, 30); $btnSaveNote.Anchor = "Bottom,Left"
$btnSaveNote.BackColor = [Drawing.Color]::FromArgb(60, 80, 100); $btnSaveNote.ForeColor = [Drawing.Color]::White; $btnSaveNote.FlatStyle = "Flat"
$bForm.Controls.Add($btnSaveNote)

$dgvB.Add_SelectionChanged({
    if ($dgvB.SelectedRows.Count -gt 0) {
        $txtNote.Text = [string]$dgvB.SelectedRows[0].Cells[20].Value
    }
})

$dgvB.Add_CellClick({
    param($sender, $e)
    if ($e.RowIndex -lt 0 -or $e.ColumnIndex -ne 0) { return }
    $rowObj = $dgvB.Rows[$e.RowIndex]
    $pairs = for ($i = 0; $i -lt $dgvB.Columns.Count; $i++) {
        "$($dgvB.Columns[$i].Name)=$($rowObj.Cells[$i].Value)"
    }
    $clipTxt = $pairs -join " | "
    try { [Windows.Forms.Clipboard]::SetText($clipTxt) } catch {}
    $lblStatusB.Text = "Fila [$($rowObj.Cells[0].Value)] copiada al portapapeles."
})

$btnSaveNote.Add_Click({
    if ($dgvB.SelectedRows.Count -eq 0) { return }
    $id = [string]$dgvB.SelectedRows[0].Cells[0].Value
    $data = Load-BenchData
    if ($data.ContainsKey($ModelPath)) {
        for ($i = 0; $i -lt $data[$ModelPath].Count; $i++) {
            if ($data[$ModelPath][$i].id -eq $id) { $data[$ModelPath][$i].annotation = $txtNote.Text }
        }
        Save-BenchData $data
        Refresh-BenchGrid
    }
})

function Get-SelectedBenchRow {
    if ($dgvB.SelectedRows.Count -eq 0) { return $null }
    $id = [string]$dgvB.SelectedRows[0].Cells[0].Value
    return ($script:CURRENT_ROWS | Where-Object { $_.id -eq $id } | Select-Object -First 1)
}

$btnRowHtml.Add_Click({
    $row = Get-SelectedBenchRow
    if ($row -and $row.htmlPath -and (Test-Path $row.htmlPath)) {
        Start-Process $row.htmlPath
    } else {
        [Windows.Forms.MessageBox]::Show("No hay archivo HTML individual para esta corrida.", "HTML")
    }
})

$btnRowLogs.Add_Click({
    $row = Get-SelectedBenchRow
    if (-not $row) { return }
    $lForm = New-Object Windows.Forms.Form
    $lForm.Text = "Logs Completos — Benchmark $($row.id)"
    $lForm.ClientSize = New-Object Drawing.Size(1100, 680)
    $lForm.WindowState = "Maximized"
    $lForm.BackColor = [Drawing.Color]::FromArgb(18, 18, 22); $lForm.ForeColor = [Drawing.Color]::White

    $btnCopyL = New-Object Windows.Forms.Button
    $btnCopyL.Text = "COPIAR TODO EL LOG"
    $btnCopyL.Location = New-Object Drawing.Point(20, 12); $btnCopyL.Size = New-Object Drawing.Size(220, 34)
    $btnCopyL.BackColor = [Drawing.Color]::Cyan; $btnCopyL.ForeColor = [Drawing.Color]::Black; $btnCopyL.FlatStyle = "Flat"
    $btnCopyL.Font = New-Object Drawing.Font("Segoe UI", 9.5, [Drawing.FontStyle]::Bold)
    $lForm.Controls.Add($btnCopyL)

    $txtL = New-Object Windows.Forms.TextBox
    $txtL.Multiline = $true; $txtL.ReadOnly = $true; $txtL.ScrollBars = "Both"; $txtL.WordWrap = $false
    $txtL.Location = New-Object Drawing.Point(20, 56); $txtL.Size = New-Object Drawing.Size(1060, 600); $txtL.Anchor = "Top,Bottom,Left,Right"
    $txtL.BackColor = [Drawing.Color]::FromArgb(10, 10, 14); $txtL.ForeColor = [Drawing.Color]::LightGreen
    $txtL.Font = New-Object Drawing.Font("Consolas", 9.5)
    $txtL.Text = if ($row.logPath -and (Test-Path $row.logPath)) { Get-Content $row.logPath -Raw } else { "Sin archivo de log guardado para esta corrida." }
    $lForm.Controls.Add($txtL)

    $btnCopyL.Add_Click({
        if ($txtL.Text) { [Windows.Forms.Clipboard]::SetText($txtL.Text) }
        $btnCopyL.Text = "COPIADO!"
    })
    $lForm.ShowDialog($bForm) | Out-Null
})

$btnRowAnalyze.Add_Click({
    $row = Get-SelectedBenchRow
    if (-not $row) { return }
    $rep = Get-AutomatedAnalysis $row $script:CURRENT_ROWS
    $aForm = New-Object Windows.Forms.Form
    $aForm.Text = "Analisis Automatizado y Graficos — $($row.id)"
    $aForm.ClientSize = New-Object Drawing.Size(1120, 720)
    $aForm.WindowState = "Maximized"
    $aForm.BackColor = [Drawing.Color]::FromArgb(20, 20, 26); $aForm.ForeColor = [Drawing.Color]::White

    $pbChart = New-Object Windows.Forms.PictureBox
    $pbChart.Location = New-Object Drawing.Point(20, 16); $pbChart.Size = New-Object Drawing.Size(1080, 260); $pbChart.Anchor = "Top,Left,Right"
    $pbChart.BackColor = [Drawing.Color]::FromArgb(28, 28, 36)
    $pbChart.Add_Paint({
        param($s, $e)
        $g = $e.Graphics
        $g.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::AntiAlias
        $w = $pbChart.ClientSize.Width; $h = $pbChart.ClientSize.Height
        $fTitle = New-Object Drawing.Font("Segoe UI", 10, [Drawing.FontStyle]::Bold)
        $fSmall = New-Object Drawing.Font("Segoe UI", 8.5)
        $g.DrawString("Velocidad (t/s) vs Objetivo (TG >= 50 t/s | PP >= 200 t/s)", $fTitle, [Drawing.Brushes]::Cyan, 15, 10)

        $items = @(
            @{ Name="PP Max";   Val=[double]$row.ppMax;  MaxRef=[Math]::Max(400.0, [double]$row.ppMax); Color=[Drawing.Color]::DeepSkyBlue },
            @{ Name="PP Media"; Val=[double]$row.ppMean; MaxRef=[Math]::Max(400.0, [double]$row.ppMax); Color=[Drawing.Color]::DodgerBlue },
            @{ Name="TG Max";   Val=[double]$row.tgMax;  MaxRef=120.0; Color=[Drawing.Color]::LimeGreen },
            @{ Name="TG Media"; Val=[double]$row.tgMean; MaxRef=120.0; Color=[Drawing.Color]::Gold }
        )
        $y = 48
        $barMaxW = [Math]::Max(200, ($w / 2) - 180)
        foreach ($it in $items) {
            $g.DrawString($it.Name, $fSmall, [Drawing.Brushes]::White, 15, $y + 4)
            $bw = [int]([Math]::Min(1.0, $it.Val / $it.MaxRef) * $barMaxW)
            $br = New-Object Drawing.SolidBrush($it.Color)
            $g.FillRectangle($br, 100, $y, [Math]::Max(4, $bw), 24)
            $g.DrawString("$($it.Val) t/s", $fSmall, [Drawing.Brushes]::White, 108 + $bw, $y + 4)
            $br.Dispose()
            $y += 42
        }

        $x2 = [int]($w / 2) + 20
        $g.DrawString("Desglose de Tokens y Estabilidad", $fTitle, [Drawing.Brushes]::LightGoldenrodYellow, $x2, 10)
        $pTok = [double]$row.promptTokens; $gTok = [double]$row.genTokens
        $totTok = [Math]::Max(1.0, $pTok + $gTok)
        $pW = [int](($pTok / $totTok) * ($w - $x2 - 40))
        $gW = [int](($gTok / $totTok) * ($w - $x2 - 40))
        $g.FillRectangle([Drawing.Brushes]::MediumPurple, $x2, 55, [Math]::Max(4, $pW), 32)
        $g.FillRectangle([Drawing.Brushes]::LimeGreen, $x2 + $pW, 55, [Math]::Max(4, $gW), 32)
        $g.DrawString("Prompt: $($row.promptTokens) tok | Gen: $($row.genTokens) tok | Tiempo: $($row.elapsedSec)s", $fSmall, [Drawing.Brushes]::White, $x2, 98)
        $stBrush = if ($rep.status -eq "OK") { [Drawing.Brushes]::LimeGreen } else { [Drawing.Brushes]::OrangeRed }
        $g.DrawString("Estado One-Shot HTML/JS: $($rep.status)", $fTitle, $stBrush, $x2, 132)
    })
    $aForm.Controls.Add($pbChart)

    $txtRep = New-Object Windows.Forms.TextBox
    $txtRep.Multiline = $true; $txtRep.ReadOnly = $true; $txtRep.ScrollBars = "Vertical"
    $txtRep.Location = New-Object Drawing.Point(20, 290); $txtRep.Size = New-Object Drawing.Size(1080, 410); $txtRep.Anchor = "Top,Bottom,Left,Right"
    $txtRep.BackColor = [Drawing.Color]::FromArgb(14, 14, 18); $txtRep.ForeColor = [Drawing.Color]::White
    $txtRep.Font = New-Object Drawing.Font("Consolas", 10)
    $hwInfo = if ($row.hw) { $row.hw } else { Get-HardwareSnapshot }
    $lines = @(
        "=== REPORTE AUTOMATIZADO (ID: $($row.id) | $($row.timestamp) | Duracion: $(Format-Duration $row.elapsedSec)) ===",
        "Estado: $($rep.status) | Web/3D OK: $(if($row.web3dOk -ne $false){'SI'}else{'NO'})",
        "Hardware: GPU=$($hwInfo.gpu) ($($hwInfo.vramTotal) MiB VRAM, libre $($hwInfo.vramFree) MiB, drv $($hwInfo.driver)) | RAM=$($hwInfo.ramTotal) GB (libre $($hwInfo.ramFree) GB) | CPU=$($hwInfo.cpu) | OS=$($hwInfo.os)",
        "",
        "[+] QUE ESTA BIEN:"
    ) + ($rep.good | ForEach-Object { "  - $_" }) + @(
        "",
        "[!] CRITICO / INESTABILIDAD:"
    ) + $(if ($rep.critical.Count -gt 0) { $rep.critical | ForEach-Object { "  - $_" } } else { @("  - Ningun problema critico detectado.") }) + @(
        "",
        "[*] QUE SE PUEDE MEJORAR / CONSEJOS:"
    ) + $(if ($rep.improve.Count -gt 0) { $rep.improve | ForEach-Object { "  - $_" } } else { @("  - Configuracion muy equilibrada.") }) + @(
        "",
        "=== VEREDICTO PARA PROYECTOS GRANDES DE PROGRAMACION ===",
        $rep.largeProjVerdict
    )
    $txtRep.Text = ($lines -join "`r`n")
    $aForm.Controls.Add($txtRep)
    $aForm.ShowDialog($bForm) | Out-Null
})

$txtBenchLog = New-Object Windows.Forms.TextBox
$txtBenchLog.Multiline = $true; $txtBenchLog.ReadOnly = $true; $txtBenchLog.ScrollBars = "Vertical"
$txtBenchLog.Location = New-Object Drawing.Point(20, 490); $txtBenchLog.Size = New-Object Drawing.Size(1240, 118); $txtBenchLog.Anchor = "Bottom,Left,Right"
$txtBenchLog.BackColor = [Drawing.Color]::FromArgb(12, 12, 16); $txtBenchLog.ForeColor = [Drawing.Color]::LightGreen
$txtBenchLog.Font = New-Object Drawing.Font("Consolas", 9)
$bForm.Controls.Add($txtBenchLog)

$pbB = New-Object Windows.Forms.ProgressBar
$pbB.Location = New-Object Drawing.Point(20, 616); $pbB.Size = New-Object Drawing.Size(1240, 18); $pbB.Anchor = "Bottom,Left,Right"
$bForm.Controls.Add($pbB)

$lblStatusB = New-Object Windows.Forms.Label
$lblStatusB.Text = if ($en) { "Ready." } else { "Listo." }
$lblStatusB.Location = New-Object Drawing.Point(20, 638); $lblStatusB.Size = New-Object Drawing.Size(1240, 22); $lblStatusB.Anchor = "Bottom,Left,Right"
$lblStatusB.ForeColor = [Drawing.Color]::Cyan
$bForm.Controls.Add($lblStatusB)

$btnExportBat.Add_Click({
    $match = Get-SelectedBenchRow
    if (-not $match) {
        [Windows.Forms.MessageBox]::Show((if ($en) { "Select a benchmark row first." } else { "Selecciona una fila del benchmark primero." }), "Export .BAT")
        return
    }
    $outBat = Export-BenchmarkBat $match
    $lblStatusB.Text = if ($en) { "Exported .BAT: $outBat" } else { "BAT exportado: $outBat" }
    [Windows.Forms.MessageBox]::Show((if ($en) { "BAT generated successfully:`n$outBat" } else { "BAT generado correctamente:`n$outBat" }), "Export .BAT")
})

$btnSet.Add_Click({
    $match = Get-SelectedBenchRow
    if ($match) {
        $script:ACTIVE_ID = $match.id
        $script:ACTIVE_CFG = $match.config
        $c = $script:ACTIVE_CFG
        $lblActiveCfg.Text = "Config activa: ctx=$(Format-CtxShort $c.ctx) | ngl=$($c.ngl) | ub=$($c.ub) | mtp=$($c.mtp) | moe=$($c.nCpuMoe) | kv=$($c.kv) | temp=$($c.temp) | reas=$($c.reasoningBudget)"
        Refresh-BenchGrid
        if ($OutSetFile) {
            $match.config | ConvertTo-Json -Depth 6 | Out-File $OutSetFile -Encoding utf8 -Force
        }
        $lblStatusB.Text = if ($en) { "Config [$($match.id)] applied and marked ★ ACTIVO." } else { "Config [$($match.id)] aplicada y marcada como ★ ACTIVO." }
    }
})

$btnResetB.Add_Click({
    if ($OutSetFile) {
        @{ _action = "RESET_DEFAULT" } | ConvertTo-Json | Out-File $OutSetFile -Encoding utf8 -Force
        $bForm.DialogResult = [Windows.Forms.DialogResult]::OK
        $bForm.Close()
    }
})

$script:benchProc = $null
$script:benchLogFile = Join-Path $CUSTOM_DIR "_bench_live.log"
$script:benchLogPos = 0

$btnCancelB.Add_Click({
    if ($script:benchTimer) { $script:benchTimer.Stop() }
    if ($script:benchProc -and -not $script:benchProc.HasExited) {
        Stop-Process -Id $script:benchProc.Id -Force -ErrorAction SilentlyContinue
    }
    Get-Process -Name "llama-server" -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
    $txtBenchLog.AppendText("[CANCELADO POR EL USUARIO]`r`n")
    $lblStatusB.Text = if ($en) { "Benchmark cancelled." } else { "Benchmark cancelado." }
    $btnRun.Enabled = $true
    $btnCancelB.Enabled = $false
})

$proMenu = New-Object Windows.Forms.ContextMenuStrip
$miLongCtx = $proMenu.Items.Add("1. Contexto Largo Real (pp@32K + Peak VRAM)")
$miSweep   = $proMenu.Items.Add("2. Auto-Sweep Seguro (llama-bench -ub 512,1024)")
$miTtft    = $proMenu.Items.Add("3. TTFT + Percentiles (P50/P95) + Peak VRAM")
$miVerify  = $proMenu.Items.Add("4. Verificar Web/3D Real (Edge Headless)")

$runProMode = {
    param($modeKey)
    if (-not $script:ACTIVE_CFG) { return }
    $txtBenchLog.Clear()
    $lblStatusB.Text = "Ejecutando Pro Benchmark ($modeKey)..."
    [Windows.Forms.Application]::DoEvents()
    $null = Invoke-ProBenchmark -Mode $modeKey -cfg $script:ACTIVE_CFG -OnLog {
        param($m)
        $txtBenchLog.AppendText("$m`r`n")
        [Windows.Forms.Application]::DoEvents()
    }
    Refresh-BenchGrid
    $lblStatusB.Text = "Pro Benchmark ($modeKey) finalizado."
}

$miLongCtx.Add_Click({ & $runProMode "longctx" })
$miSweep.Add_Click({ & $runProMode "autosweep" })
$miTtft.Add_Click({ & $runProMode "ttft" })
$miVerify.Add_Click({ & $runProMode "verifyhtml" })

$btnProBench.Add_Click({
    $proMenu.Show($btnProBench, (New-Object Drawing.Point(0, $btnProBench.Height)))
})

$btnRun.Add_Click({
    if (-not $script:ACTIVE_CFG) { return }
    $btnRun.Enabled = $false
    $btnCancelB.Enabled = $true
    $txtBenchLog.Clear()
    $pbB.Value = 5
    $lblStatusB.Text = if ($en) { "Starting benchmark (opening server console + live log)..." } else { "Iniciando benchmark (abriendo consola del server + log en vivo)..." }

    $tmpCfgRun = Join-Path $CUSTOM_DIR "_bench_run_cfg.json"
    $script:ACTIVE_CFG | ConvertTo-Json -Depth 6 | Out-File $tmpCfgRun -Encoding utf8 -Force
    Remove-Item $script:benchLogFile -Force -ErrorAction SilentlyContinue
    $script:benchLogPos = 0

    $psiB = New-Object System.Diagnostics.ProcessStartInfo
    $psiB.FileName = "powershell.exe"
    $psiB.Arguments = "-NoProfile -ExecutionPolicy Bypass -File `"$PSCommandPath`" -CliRun -ConfigJson `"$tmpCfgRun`" -OutSetFile `"$($script:benchLogFile)`""
    $psiB.UseShellExecute = $false
    $psiB.CreateNoWindow = $true
    $psiB.WorkingDirectory = $CUSTOM_DIR
    $script:benchProc = [System.Diagnostics.Process]::Start($psiB)

    $script:benchTimer = New-Object Windows.Forms.Timer
    $script:benchTimer.Interval = 250
    $script:benchTimer.Add_Tick({
        if (Test-Path $script:benchLogFile) {
            try {
                $fs = [System.IO.File]::Open($script:benchLogFile, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read, [System.IO.FileShare]::ReadWrite)
                if ($fs.Length -gt $script:benchLogPos) {
                    $fs.Seek($script:benchLogPos, [System.IO.SeekOrigin]::Begin) | Out-Null
                    $sr = New-Object System.IO.StreamReader($fs, [System.Text.Encoding]::UTF8)
                    $chunk = $sr.ReadToEnd()
                    $script:benchLogPos = $fs.Position
                    $sr.Dispose()
                    foreach ($line in ($chunk -split "`r?`n")) {
                        if ($line -eq "") { continue }
                        if ($line -match "^\[PROGRESS:(\d+)\]") {
                            $pbB.Value = [Math]::Min(100, [Math]::Max(0, [int]$Matches[1]))
                        }
                        elseif ($line -match "^\[LOG\]\s*(.+)$") {
                            $lblStatusB.Text = $Matches[1]
                            $txtBenchLog.AppendText("$($Matches[1])`r`n")
                        }
                        else {
                            $txtBenchLog.AppendText("$line`r`n")
                        }
                    }
                }
                $fs.Dispose()
            } catch {}
        }
        if ($script:benchProc -and $script:benchProc.HasExited) {
            $script:benchTimer.Stop(); $script:benchTimer.Dispose()
            $btnRun.Enabled = $true
            $btnCancelB.Enabled = $false
            Refresh-BenchGrid
            if ($script:benchProc.ExitCode -eq 0) {
                $pbB.Value = 100
                $lblStatusB.Text = if ($en) { "Benchmark completed!" } else { "Benchmark completado!" }
            } else {
                $lblStatusB.Text = if ($en) { "Benchmark failed (check console/log)." } else { "Benchmark fallo (revisa la consola/log)." }
            }
        }
    })
    $script:benchTimer.Start()
})

$bForm.ShowDialog() | Out-Null
