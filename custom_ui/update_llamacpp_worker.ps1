param(
    [ValidateSet("source", "prebuilt")]
    [string]$Mode = "source",
    [string]$PrebuiltZipUrl = "",
    [string]$PrebuiltCudartUrl = "",
    [switch]$SkipBuild
)

$ErrorActionPreference = "Continue"
$CUSTOM_DIR = $PSScriptRoot
$REPO_ROOT = Split-Path $CUSTOM_DIR -Parent
Set-Location $REPO_ROOT

function Clear-OldArtifacts {
    param([bool]$KeepBuildBin)
    Write-Output "[STEP] Limpiando archivos viejos para liberar espacio en disco..."
    foreach ($dir in @("_custom_backup", "dist_temp", "_update_dl")) {
        $p = Join-Path $REPO_ROOT $dir
        if (Test-Path $p) { Remove-Item -Recurse -Force $p -ErrorAction SilentlyContinue }
    }
    $buildDir = Join-Path $REPO_ROOT "build"
    if (Test-Path $buildDir) {
        if ($KeepBuildBin) {
            Get-ChildItem -Path $buildDir -Force -ErrorAction SilentlyContinue | Where-Object { $_.Name -ne "bin" } | ForEach-Object {
                Remove-Item -Recurse -Force $_.FullName -ErrorAction SilentlyContinue
            }
            Get-ChildItem -Path (Join-Path $buildDir "bin\Release") -Include "*.pdb","*.exp","*.lib","*.ilk" -Recurse -ErrorAction SilentlyContinue | ForEach-Object {
                Remove-Item -Force $_.FullName -ErrorAction SilentlyContinue
            }
        }
        else {
            Remove-Item -Recurse -Force $buildDir -ErrorAction SilentlyContinue
        }
    }
}

$backupDir = Join-Path $REPO_ROOT "_custom_backup"
if (Test-Path $backupDir) { Remove-Item -Recurse -Force $backupDir -ErrorAction SilentlyContinue }
New-Item -ItemType Directory -Path $backupDir -Force | Out-Null

Write-Output "[PROGRESS:10]"
Write-Output "[STEP] Respaldando carpeta custom_ui..."
Copy-Item -Path (Join-Path $CUSTOM_DIR "*") -Destination $backupDir -Recurse -Force

if ($Mode -eq "prebuilt") {
    if (-not $PrebuiltZipUrl) {
        Write-Output "[ERROR] No se proporciono URL del binario precompilado."
        exit 4
    }
    Write-Output "[PROGRESS:20]"
    Write-Output "[STEP] Sincronizando scripts/templates con upstream..."
    & git fetch upstream 2>&1 | ForEach-Object { Write-Output $_ }
    $ahead = (& git rev-list --count HEAD..upstream/master 2>$null)
    if ($ahead -match "^\d+$" -and [int]$ahead -gt 0) {
        & git checkout -- custom_ui 2>$null
        & git merge -X theirs upstream/master --no-edit 2>&1 | ForEach-Object { Write-Output $_ }
        if ($LASTEXITCODE -ne 0) {
            & git merge --abort 2>&1 | Out-Null
        }
    }

    Write-Output "[PROGRESS:35]"
    Write-Output "[STEP] Eliminando build anterior para liberar espacio..."
    $buildDir = Join-Path $REPO_ROOT "build"
    if (Test-Path $buildDir) { Remove-Item -Recurse -Force $buildDir -ErrorAction SilentlyContinue }

    $dlDir = Join-Path $REPO_ROOT "_update_dl"
    New-Item -ItemType Directory -Path $dlDir -Force | Out-Null
    $releaseDir = Join-Path $REPO_ROOT "build\bin\Release"
    New-Item -ItemType Directory -Path $releaseDir -Force | Out-Null

    try {
        [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
        $mainZip = Join-Path $dlDir "llama-win-cuda.zip"
        Write-Output "[PROGRESS:45]"
        Write-Output "[STEP] Descargando binario precompilado oficial..."
        Invoke-WebRequest -Uri $PrebuiltZipUrl -OutFile $mainZip -UseBasicParsing
        Write-Output "[PROGRESS:65]"
        Write-Output "[STEP] Extrayendo binario en build\bin\Release..."
        Expand-Archive -Path $mainZip -DestinationPath $releaseDir -Force

        if ($PrebuiltCudartUrl) {
            $cudartZip = Join-Path $dlDir "cudart-win-cuda.zip"
            Write-Output "[PROGRESS:75]"
            Write-Output "[STEP] Descargando runtime CUDA oficial (cudart)..."
            Invoke-WebRequest -Uri $PrebuiltCudartUrl -OutFile $cudartZip -UseBasicParsing
            Write-Output "[PROGRESS:85]"
            Write-Output "[STEP] Extrayendo runtime CUDA..."
            Expand-Archive -Path $cudartZip -DestinationPath $releaseDir -Force
        }
    }
    catch {
        Write-Output "[ERROR] Fallo descarga/extraccion: $($_.Exception.Message)"
        Copy-Item -Path (Join-Path $backupDir "*") -Destination $CUSTOM_DIR -Recurse -Force
        Remove-Item -Recurse -Force $dlDir -ErrorAction SilentlyContinue
        Remove-Item -Recurse -Force $backupDir -ErrorAction SilentlyContinue
        exit 5
    }

    Write-Output "[PROGRESS:92]"
    Write-Output "[STEP] Restaurando custom_ui y borrando temporales..."
    Copy-Item -Path (Join-Path $backupDir "*") -Destination $CUSTOM_DIR -Recurse -Force
    Clear-OldArtifacts -KeepBuildBin $true

    Write-Output "[PROGRESS:100]"
    Write-Output "[OK] Actualizacion precompilada completada correctamente."
    exit 0
}

Write-Output "[PROGRESS:25]"
Write-Output "[STEP] Descargando cambios de upstream (ggml-org/llama.cpp)..."
& git fetch upstream 2>&1 | ForEach-Object { Write-Output $_ }
if ($LASTEXITCODE -ne 0) {
    Write-Output "[ERROR] Fallo git fetch upstream."
    exit 1
}

$ahead = (& git rev-list --count HEAD..upstream/master 2>$null)
Write-Output "[INFO] Commits nuevos en upstream/master: $ahead"

Write-Output "[PROGRESS:40]"
Write-Output "[STEP] Fusionando upstream/master..."
if ($ahead -match "^\d+$" -and [int]$ahead -gt 0) {
    & git checkout -- custom_ui 2>$null
    & git merge -X theirs upstream/master --no-edit 2>&1 | ForEach-Object { Write-Output $_ }
    if ($LASTEXITCODE -ne 0) {
        Write-Output "[ERROR] Conflicto al fusionar upstream/master. Ejecutando git merge --abort y restaurando backup..."
        & git merge --abort 2>&1 | Out-Null
        Copy-Item -Path (Join-Path $backupDir "*") -Destination $CUSTOM_DIR -Recurse -Force
        Remove-Item -Recurse -Force $backupDir -ErrorAction SilentlyContinue
        exit 2
    }
}
else {
    Write-Output "[INFO] El repositorio ya esta al dia con upstream/master."
}

Write-Output "[PROGRESS:55]"
Write-Output "[STEP] Restaurando custom_ui..."
Copy-Item -Path (Join-Path $backupDir "*") -Destination $CUSTOM_DIR -Recurse -Force

if (-not $SkipBuild) {
    Write-Output "[PROGRESS:65]"
    Write-Output "[STEP] Compilando llama-server.exe (MSBuild VS2022 sin Ninja, RTX 5080 sm_120a)..."
    & powershell -NoProfile -ExecutionPolicy Bypass -File (Join-Path $CUSTOM_DIR "compilar_para_5080.ps1") 2>&1 | ForEach-Object { Write-Output $_ }
    if ($LASTEXITCODE -ne 0) {
        Write-Output "[ERROR] Fallo la compilacion de llama.cpp."
        exit 3
    }
}

Write-Output "[PROGRESS:92]"
Clear-OldArtifacts -KeepBuildBin $true

Write-Output "[PROGRESS:100]"
Write-Output "[OK] Actualizacion y compilacion completadas; archivos intermedios eliminados."
exit 0
