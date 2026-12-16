# ═══════════════════════════════════════════════════════════════
# Llama.cpp Elite Orchestrator — RTX 5080 Blackwell
# GUI Unificada: Modelo + Settings en una sola ventana
# ═══════════════════════════════════════════════════════════════
param(
    [switch]$Test,
    [switch]$Headless,
    [switch]$Status,
    [switch]$WaitReady,
    [int]$Port = 5050,
    [int]$TimeoutSec = 180,
    [string]$ModelPath = "",
    [string]$Ctx = "131072",
    [string]$Ngl = "99",
    [string]$Np = "1",
    [string]$Ub = "Default",
    [string]$Kv = "q4_0",
    [string]$KvD = "default",
    [string]$HermesCfg = "",
    [string]$Mtp = "auto",
    [string]$Dflash = "auto",
    [string]$DraftPath = "",
    [string]$Temp = "0.4",
    [string]$TopP = "0.95",
    [string]$TopK = "20",
    [string]$MinP = "0.0",
    [string]$PresenceP = "0.0",
    [string]$RepeatP = "1.0",
    [switch]$Lan,
    [switch]$Tavily
)

Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
[System.Windows.Forms.Application]::EnableVisualStyles()

if (-not ([System.Management.Automation.PSTypeName]'GgufDetector').Type) {
    Add-Type -TypeDefinition @"
using System;
using System.IO;
using System.Text;
using System.Collections.Generic;

public class GgufDetector {
    public static string DetectMtp(string filePath) {
        if (string.IsNullOrEmpty(filePath) || !File.Exists(filePath)) return "NO";

        string dir = Path.GetDirectoryName(filePath);
        bool hasExt = false;
        try {
            var files = Directory.GetFiles(dir, "mtp-*.gguf");
            foreach (var f in files) {
                if (!f.Equals(filePath, StringComparison.OrdinalIgnoreCase)) {
                    hasExt = true;
                    break;
                }
            }
        } catch {}

        bool hasInt = false;
        try {
            using (var fs = File.OpenRead(filePath))
            using (var br = new BinaryReader(fs)) {
                byte[] magic = br.ReadBytes(4);
                if (Encoding.ASCII.GetString(magic) == "GGUF") {
                    uint version = br.ReadUInt32();
                    ulong nTensors = br.ReadUInt64();
                    ulong nKv = br.ReadUInt64();

                    for (ulong i = 0; i < nKv; i++) {
                        ulong kLen = br.ReadUInt64();
                        if (kLen > 65536) break;
                        fs.Seek((long)kLen, SeekOrigin.Current);
                        uint vt = br.ReadUInt32();
                        SkipKvVal(br, fs, vt);
                    }

                    for (ulong i = 0; i < nTensors; i++) {
                        ulong tLen = br.ReadUInt64();
                        if (tLen > 65536) break;
                        byte[] nameBytes = br.ReadBytes((int)tLen);
                        string tName = Encoding.UTF8.GetString(nameBytes);
                        uint ndims = br.ReadUInt32();
                        fs.Seek(ndims * 8 + 12, SeekOrigin.Current);

                        if (tName.Contains("nextn")) {
                            hasInt = true;
                            break;
                        }
                    }
                }
            }
        } catch {}

        if (hasInt && hasExt) return "Ambos";
        if (hasInt) return "Interno";
        if (hasExt) return "Externo";
        return "NO";
    }

    private static void SkipKvVal(BinaryReader br, Stream fs, uint vt) {
        switch (vt) {
            case 0: case 1: case 7: fs.Seek(1, SeekOrigin.Current); break;
            case 2: case 3: fs.Seek(2, SeekOrigin.Current); break;
            case 4: case 5: case 6: fs.Seek(4, SeekOrigin.Current); break;
            case 10: case 11: case 12: fs.Seek(8, SeekOrigin.Current); break;
            case 8:
                ulong sLen = br.ReadUInt64();
                if (sLen <= 65536) fs.Seek((long)sLen, SeekOrigin.Current);
                break;
            case 9:
                uint itemType = br.ReadUInt32();
                ulong arrLen = br.ReadUInt64();
                for (ulong j = 0; j < arrLen; j++) {
                    SkipKvVal(br, fs, itemType);
                }
                break;
        }
    }
}
"@ -Language CSharp
}


$CONFIG_PATH = Join-Path $PSScriptRoot "config_server.json"
$LAUNCH_STATE = Join-Path $PSScriptRoot "launch_state.json"
$DEFAULT_MODEL_ROOT = "$env:USERPROFILE\.lmstudio\models"
$DEFAULT_HERMES_CFG = "$env:USERPROFILE\.hermes\config.yaml"

# ── Detección automática de Tavily API Key ──
$TAVILY_KEY_FOUND = ($null -ne $env:TAVILY_API_KEY -and $env:TAVILY_API_KEY.Trim() -ne "")
$TAVILY_KEY_SHORT = if ($TAVILY_KEY_FOUND) { "..." + $env:TAVILY_API_KEY.Substring([Math]::Max(0, $env:TAVILY_API_KEY.Length - 6)) } else { "NO ENCONTRADA" }



# ── Cargar Configuración ──
$EXPOSE_LAN = $false
$script:UI_LANG = "es"
if (Test-Path $CONFIG_PATH) {
    try {
        $config = Get-Content $CONFIG_PATH | ConvertFrom-Json
        $MODEL_ROOT = $config.ModelRoot
        $HERMES_CFG = $config.HermesConfig
        if ($config.ExposeLan -eq $true) { $EXPOSE_LAN = $true }
        if ($config.Language -in @("es", "en")) { $script:UI_LANG = $config.Language }
    }
    catch {
        $MODEL_ROOT = $DEFAULT_MODEL_ROOT
        $HERMES_CFG = $DEFAULT_HERMES_CFG
    }
}
else {
    $MODEL_ROOT = $DEFAULT_MODEL_ROOT
    $HERMES_CFG = $DEFAULT_HERMES_CFG
}

if (-not $MODEL_ROOT -or -not (Test-Path $MODEL_ROOT)) { $MODEL_ROOT = $DEFAULT_MODEL_ROOT }
if (-not $HERMES_CFG) { $HERMES_CFG = $DEFAULT_HERMES_CFG }

$RESULT_FILE = "$env:TEMP\llama_launch.txt"

# ── Funciones Core ──
function Get-GGUFModels {
    param([string]$path)
    if (-not (Test-Path $path)) { return @() }
    return @(Get-ChildItem -Path $path -Filter "*.gguf" -Recurse | Where-Object { $_.Name -notmatch "mmproj|dspark|dflash" })
}

# ── Detección de MTP por inspección binaria ultra-rápida en C# (<15ms) ──
function Get-MtpKind {
    param([string]$fullName)
    return [GgufDetector]::DetectMtp($fullName)
}

function Get-MtpCapable {
    param([string]$fullName)
    $kind = Get-MtpKind $fullName
    return ($kind -ne 'NO')
}

# ── Detección de Muse Glimmer (necesita DFlash drafter, no MTP) ──
function Get-MuseCapable {
    param([string]$fullName)
    $fileName = Split-Path $fullName -Leaf
    $dirName = Split-Path (Split-Path $fullName -Parent) -Leaf
    return (($fileName -match "muse") -or ($dirName -match "muse"))
}

# ── Buscar el drafter DFlash / DSpark junto al modelo (dflash*.gguf, dspark*.gguf o *assistant*.gguf) ──
function Get-DflashPath {
    param([string]$modelFullName)
    $modelDir = Split-Path $modelFullName -Parent
    $candidates = @(Get-ChildItem -Path $modelDir -Filter "*.gguf" -ErrorAction SilentlyContinue | Where-Object { $_.Name -match "dflash|dspark|draft|assistant" -and $_.FullName -ne $modelFullName })
    if ($candidates.Count -gt 0) { return $candidates[0].FullName }
    $parentDir = Split-Path $modelDir -Parent
    $candidates2 = @(Get-ChildItem -Path $parentDir -Filter "*.gguf" -Recurse -ErrorAction SilentlyContinue | Where-Object { $_.Name -match "dflash|dspark|draft|assistant" -and $_.FullName -ne $modelFullName })
    if ($candidates2.Count -gt 0) { return $candidates2[0].FullName }
    return ""
}

# ── Buscar el drafter DSpark junto al modelo (dspark*.gguf) ──
function Get-DsparkPath {
    param([string]$modelFullName)
    if (-not $modelFullName -or -not (Test-Path $modelFullName)) { return "" }
    $modelDir = Split-Path $modelFullName -Parent
    $candidates = @(Get-ChildItem -Path $modelDir -Filter "dspark*.gguf" -ErrorAction SilentlyContinue | Where-Object { $_.FullName -ne $modelFullName })
    if ($candidates.Count -gt 0) { return $candidates[0].FullName }
    $parentDir = Split-Path $modelDir -Parent
    $candidates2 = @(Get-ChildItem -Path $parentDir -Filter "dspark*.gguf" -Recurse -ErrorAction SilentlyContinue | Where-Object { $_.FullName -ne $modelFullName })
    if ($candidates2.Count -gt 0) { return $candidates2[0].FullName }
    return ""
}

# ── Habilitar/deshabilitar el checkbox DSpark según exista el GGUF del modelo ──
function Set-DsparkState {
    param([string]$modelFullName)
    $ds = Get-DsparkPath $modelFullName
    if ($ds) {
        $chkDspark.Enabled = $true
        $lblDsparkPath.Text = "DSpark detectado: $(Split-Path $ds -Leaf)"
        $lblDsparkPath.ForeColor = [Drawing.Color]::Orange
    }
    else {
        $chkDspark.Enabled = $false
        $chkDspark.Checked = $false
        $lblDsparkPath.Text = "DSpark: no hay GGUF para este modelo"
        $lblDsparkPath.ForeColor = [Drawing.Color]::DarkGray
    }
}

# ── Buscar el proyector de visión MMProj junto al modelo (mmproj*.gguf) ──
function Get-MmprojPath {
    param([string]$modelFullName)
    if (-not $modelFullName -or -not (Test-Path $modelFullName)) { return "" }
    $modelDir = Split-Path $modelFullName -Parent
    # Filtro estricto: nombre debe EMPEZAR con mmproj (evita falsos positivos)
    $candidates = @(Get-ChildItem -Path $modelDir -Filter "mmproj*.gguf" -ErrorAction SilentlyContinue | Where-Object { $_.FullName -ne $modelFullName })
    if ($candidates.Count -gt 0) { return $candidates[0].FullName }
    $parentDir = Split-Path $modelDir -Parent
    $candidates2 = @(Get-ChildItem -Path $parentDir -Filter "mmproj*.gguf" -Recurse -ErrorAction SilentlyContinue | Where-Object { $_.FullName -ne $modelFullName })
    if ($candidates2.Count -gt 0) { return $candidates2[0].FullName }
    return ""
}

# ── Spec del modelo: dflash / mtp / ngram ──
function Get-SpecKind {
    param([string]$fullName)
    if (Get-MuseCapable $fullName) { return "dflash" }
    if (Get-DflashPath $fullName) { return "dflash" }
    if (Get-MtpCapable $fullName) { return "mtp" }
    return "ngram"
}

# ── Formulario (Elite Design) ──
$form = New-Object Windows.Forms.Form
$form.Text = "Llama.cpp Elite Orchestrator - RTX 5080 Blackwell"
$form.ClientSize = New-Object Drawing.Size(960, 940)
$form.StartPosition = "CenterScreen"
$form.BackColor = [Drawing.Color]::FromArgb(25, 25, 25)
$form.ForeColor = [Drawing.Color]::White
$form.Font = New-Object Drawing.Font("Segoe UI", 10)
$form.FormBorderStyle = "Sizable"

# ── Cabecera: Rutas ──
$lblPath = New-Object Windows.Forms.Label
$lblPath.Text = "Carpeta Modelos:"; $lblPath.Location = New-Object Drawing.Point(20, 15); $lblPath.AutoSize = $true; $form.Controls.Add($lblPath)

$txtPath = New-Object Windows.Forms.TextBox
$txtPath.Text = $MODEL_ROOT; $txtPath.Location = New-Object Drawing.Point(160, 13); $txtPath.Size = New-Object Drawing.Size(690, 28)
$txtPath.BackColor = [Drawing.Color]::FromArgb(50, 50, 50); $txtPath.ForeColor = [Drawing.Color]::LimeGreen; $form.Controls.Add($txtPath)

$btnBrowse = New-Object Windows.Forms.Button
$btnBrowse.Text = "FOLDER"; $btnBrowse.Location = New-Object Drawing.Point(860, 12); $btnBrowse.Size = New-Object Drawing.Size(80, 30); $btnBrowse.BackColor = [Drawing.Color]::FromArgb(70, 70, 70); $form.Controls.Add($btnBrowse)

$lblHermes = New-Object Windows.Forms.Label
$lblHermes.Text = "Hermes Config:"; $lblHermes.Location = New-Object Drawing.Point(20, 55); $lblHermes.AutoSize = $true; $form.Controls.Add($lblHermes)

$txtHermes = New-Object Windows.Forms.TextBox
$txtHermes.Text = $HERMES_CFG; $txtHermes.Location = New-Object Drawing.Point(160, 53); $txtHermes.Size = New-Object Drawing.Size(690, 28)
$txtHermes.BackColor = [Drawing.Color]::FromArgb(50, 50, 50); $txtHermes.ForeColor = [Drawing.Color]::DeepSkyBlue; $form.Controls.Add($txtHermes)

$btnHermes = New-Object Windows.Forms.Button
$btnHermes.Text = "CONFIG"; $btnHermes.Location = New-Object Drawing.Point(860, 52); $btnHermes.Size = New-Object Drawing.Size(80, 30); $btnHermes.BackColor = [Drawing.Color]::FromArgb(70, 70, 70); $form.Controls.Add($btnHermes)

# ── Buscador Veloce ──
$lblS = New-Object Windows.Forms.Label
$lblS.Text = "Buscador:"; $lblS.Location = New-Object Drawing.Point(20, 95); $lblS.AutoSize = $true; $form.Controls.Add($lblS)

$txtS = New-Object Windows.Forms.TextBox
$txtS.Location = New-Object Drawing.Point(160, 93); $txtS.Size = New-Object Drawing.Size(640, 28)
$txtS.BackColor = [Drawing.Color]::FromArgb(45, 45, 45); $txtS.ForeColor = [Drawing.Color]::White; $form.Controls.Add($txtS)

$cLang = New-Object Windows.Forms.ComboBox
$cLang.Location = New-Object Drawing.Point(810, 92); $cLang.Size = New-Object Drawing.Size(130, 28)
$cLang.DropDownStyle = "DropDownList"
$cLang.BackColor = [Drawing.Color]::FromArgb(50, 50, 50); $cLang.ForeColor = [Drawing.Color]::White; $cLang.FlatStyle = "Flat"
@("🇪🇸 Español", "🇺🇸 English") | ForEach-Object { $cLang.Items.Add($_) | Out-Null }
$cLang.SelectedIndex = if ($script:UI_LANG -eq "en") { 1 } else { 0 }
$form.Controls.Add($cLang)

# ── DataGridView (Elite Table Style) ──
$dgv = New-Object Windows.Forms.DataGridView
$dgv.Location = New-Object Drawing.Point(20, 135); $dgv.Size = New-Object Drawing.Size(920, 238)
$dgv.Anchor = "Top,Left,Right,Bottom"
$dgv.BackgroundColor = [Drawing.Color]::FromArgb(35, 35, 35); $dgv.BorderStyle = "None"
$dgv.CellBorderStyle = "SingleHorizontal"; $dgv.GridColor = [Drawing.Color]::FromArgb(60, 60, 60)
$dgv.ColumnHeadersDefaultCellStyle.BackColor = [Drawing.Color]::FromArgb(50, 50, 50)
$dgv.ColumnHeadersDefaultCellStyle.ForeColor = [Drawing.Color]::LimeGreen
$dgv.ColumnHeadersDefaultCellStyle.Font = New-Object Drawing.Font("Segoe UI", 10, [Drawing.FontStyle]::Bold)
$dgv.EnableHeadersVisualStyles = $false
$dgv.DefaultCellStyle.BackColor = [Drawing.Color]::FromArgb(40, 40, 40)
$dgv.DefaultCellStyle.ForeColor = [Drawing.Color]::White
$dgv.DefaultCellStyle.SelectionBackColor = [Drawing.Color]::FromArgb(0, 180, 0)
$dgv.DefaultCellStyle.SelectionForeColor = [Drawing.Color]::Black
$dgv.RowTemplate.Height = 32; $dgv.RowHeadersVisible = $false; $dgv.AllowUserToAddRows = $false; $dgv.ReadOnly = $true
$dgv.SelectionMode = "FullRowSelect"; $dgv.MultiSelect = $false
$dgv.ColumnCount = 7
$dgv.Columns[0].Name = "Modelo"; $dgv.Columns[0].Width = 285
$dgv.Columns[1].Name = "GB"; $dgv.Columns[1].Width = 55
$dgv.Columns[2].Name = "Origen"; $dgv.Columns[2].Width = 210
$dgv.Columns[3].Name = "MTP"; $dgv.Columns[3].Width = 75
$dgv.Columns[4].Name = "Rec PP"; $dgv.Columns[4].Width = 130
$dgv.Columns[5].Name = "Rec TG"; $dgv.Columns[5].Width = 130
$dgv.Columns[6].Visible = $false
$form.Controls.Add($dgv)

$BENCH_DATA_PATH = Join-Path $PSScriptRoot "benchmarks_data.json"
function Get-ModelRecordPair($fullPath) {
    if (-not (Test-Path $BENCH_DATA_PATH)) { return @("-", "-") }
    try {
        $raw = Get-Content $BENCH_DATA_PATH -Raw | ConvertFrom-Json
        $prop = $raw.PSObject.Properties[$fullPath]
        if (-not $prop -or -not $prop.Value) { return @("-", "-") }
        $rows = @($prop.Value)
        if ($rows.Count -eq 0) { return @("-", "-") }
        $bestPP = ($rows | Sort-Object { [double]$_.ppMax } -Descending | Select-Object -First 1)
        $bestTG = ($rows | Sort-Object { [double]$_.tgMax } -Descending | Select-Object -First 1)
        return @("$($bestPP.ppMax) / $($bestPP.ppMean)", "$($bestTG.tgMax) / $($bestTG.tgMean)")
    } catch { return @("-", "-") }
}

function Update-Grid {
    $currentModel = if ($dgv.SelectedRows.Count -gt 0) { $dgv.SelectedRows[0].Cells[6].Value } else { "" }
    $dgv.Rows.Clear()
    $models = Get-GGUFModels $txtPath.Text
    foreach ($m in $models) {
        if ($m.Name -like "*$($txtS.Text)*") {
            $origen = $m.Directory.Parent.Name + "/" + $m.Directory.Name
            $mtpStr = Get-MtpKind $m.FullName
            $rec = Get-ModelRecordPair $m.FullName
            $idx = $dgv.Rows.Add($m.Name, [math]::round($m.Length / 1GB, 2), $origen, $mtpStr, $rec[0], $rec[1], $m.FullName)
            if ($m.FullName -eq $currentModel) { $dgv.Rows[$idx].Selected = $true }
        }
    }
    if ($dgv.SelectedRows.Count -eq 0 -and $dgv.Rows.Count -gt 0) { $dgv.Rows[0].Selected = $true }
}
Update-Grid

# ── Configuraciones Guardadas por Modelo (sin duplicados) ──
$lblPresets = New-Object Windows.Forms.Label
$lblPresets.Text = "Configs Guardadas:"; $lblPresets.Location = New-Object Drawing.Point(20, 383); $lblPresets.AutoSize = $true; $lblPresets.Anchor = "Bottom,Left"; $lblPresets.ForeColor = [Drawing.Color]::Gold
$form.Controls.Add($lblPresets)

$cSavedPresets = New-Object Windows.Forms.ComboBox
$cSavedPresets.Location = New-Object Drawing.Point(160, 380); $cSavedPresets.Size = New-Object Drawing.Size(610, 26); $cSavedPresets.Anchor = "Bottom,Left,Right"
$cSavedPresets.DropDownStyle = "DropDownList"; $cSavedPresets.BackColor = [Drawing.Color]::FromArgb(45, 45, 50); $cSavedPresets.ForeColor = [Drawing.Color]::LightGoldenrodYellow; $cSavedPresets.FlatStyle = "Flat"
$form.Controls.Add($cSavedPresets)

$btnSavePreset = New-Object Windows.Forms.Button
$btnSavePreset.Text = "Guardar Config"; $btnSavePreset.Location = New-Object Drawing.Point(780, 379); $btnSavePreset.Size = New-Object Drawing.Size(160, 28); $btnSavePreset.Anchor = "Bottom,Right"
$btnSavePreset.BackColor = [Drawing.Color]::FromArgb(65, 85, 45); $btnSavePreset.ForeColor = [Drawing.Color]::White; $btnSavePreset.FlatStyle = "Flat"
$form.Controls.Add($btnSavePreset)

# ── Eventos Selectores ──
$btnBrowse.Add_Click({ $fbd = New-Object Windows.Forms.FolderBrowserDialog; if ($fbd.ShowDialog() -eq "OK") { $txtPath.Text = $fbd.SelectedPath; Update-Grid } })
$btnHermes.Add_Click({ $ofd = New-Object Windows.Forms.OpenFileDialog; $ofd.Filter = "YAML|*.yaml"; if ($ofd.ShowDialog() -eq "OK") { $txtHermes.Text = $ofd.FileName } })
$txtPath.Add_TextChanged({ Update-Grid })
$txtS.Add_TextChanged({ Update-Grid })

# ── Panel de Settings (Premium Original) ──
$pnl = New-Object Windows.Forms.GroupBox
$pnl.Text = "  Optimizacion de Inferencia Blackwell RTX 5080  "
$pnl.ForeColor = [Drawing.Color]::LimeGreen
$pnl.Location = New-Object Drawing.Point(20, 415); $pnl.Size = New-Object Drawing.Size(920, 420); $pnl.Anchor = "Bottom,Left,Right"
$form.Controls.Add($pnl)

# Panel interior con scroll (GroupBox no es scrollable en .NET Framework)
$pnlInner = New-Object Windows.Forms.Panel
$pnlInner.Location = New-Object Drawing.Point(12, 22); $pnlInner.Size = New-Object Drawing.Size(896, 385); $pnlInner.Anchor = "Top,Left,Right,Bottom"
$pnlInner.AutoScroll = $true
$pnlInner.AutoScrollMinSize = New-Object Drawing.Size(0, 740)
$pnl.Controls.Add($pnlInner)

function New-Setting {
    param($title, $x, $items, $def, $tip)
    $lbl = New-Object Windows.Forms.Label; $lbl.Text = $title; $lbl.Location = New-Object Drawing.Point($x, 30); $lbl.Width = 200; $lbl.ForeColor = "White"; $pnlInner.Controls.Add($lbl)
    $cb = New-Object Windows.Forms.ComboBox; $cb.Location = New-Object Drawing.Point($x, 55); $cb.Width = 200; $cb.DropDownStyle = "DropDownList"; $cb.BackColor = [Drawing.Color]::FromArgb(50, 50, 50); $cb.ForeColor = [Drawing.Color]::White; $cb.FlatStyle = "Flat"
    foreach ($i in $items) { $cb.Items.Add($i) | Out-Null }; $cb.SelectedIndex = $def; $pnlInner.Controls.Add($cb)
    $tipLbl = New-Object Windows.Forms.Label; $tipLbl.Text = $tip; $tipLbl.ForeColor = [Drawing.Color]::Gray; $tipLbl.Location = New-Object Drawing.Point($x, 85); $tipLbl.Size = New-Object Drawing.Size(210, 40); $tipLbl.Font = New-Object Drawing.Font("Segoe UI", 8); $pnlInner.Controls.Add($tipLbl)
    return $cb
}

$cCtx = New-Setting "Contexto (Tokens)" 15 @("32768 (32K)", "65536 (64K)", "131072 (128K)", "163840 (160K)", "196608 (192K)", "262144 (256K)") 4 "Memoria del modelo"
$cGpu = New-Setting "GPU Layers (-ngl)" 240 @("99 - Max FPS (64K)", "60 - Balanced", "32 - Seguro 128K (16GB)", "24 - Ultra Seguro") 0 "Capas en VRAM"
$cPar = New-Setting "Parallel Slots (-np)" 465 @("1 - Solo Yo", "2 - Con Hermes", "4 - Multi") 0 "Sesiones simultaneas"
$cBat = New-Setting "uBatch Size (-ub)" 690 @("Sin flag (binario=512)", "64", "128", "256", "512", "1024", "2048", "4096") 0 "Sin flag = 512 (binario). Qwen4 = 1024"

# Ajuste dinamico inteligente para Inkling-2 en RTX 5080 (16GB VRAM):
# (SIN ajustes automáticos: el usuario elige ctx y ngl libremente)

$lblKv = New-Object Windows.Forms.Label
$lblKv.Text = "KV Cache Type:"; $lblKv.Location = New-Object Drawing.Point(15, 130); $lblKv.AutoSize = $true; $lblKv.ForeColor = [Drawing.Color]::LightGoldenrodYellow
$pnlInner.Controls.Add($lblKv)

$cKv = New-Object Windows.Forms.ComboBox
$cKv.Location = New-Object Drawing.Point(160, 128); $cKv.Width = 200; $cKv.DropDownStyle = "DropDownList"
$cKv.BackColor = [Drawing.Color]::FromArgb(50, 50, 50); $cKv.ForeColor = [Drawing.Color]::LightGoldenrodYellow; $cKv.FlatStyle = "Flat"
@("q4_0 (Recomendado)", "q8_0", "f16 (Máx. Calidad)") | ForEach-Object { $cKv.Items.Add($_) | Out-Null }
$cKv.SelectedIndex = 0
$pnlInner.Controls.Add($cKv)

$lblKvTip = New-Object Windows.Forms.Label
$lblKvTip.Text = "q4_0: -60% VRAM vs f16. q8_0: calidad+velocidad (128K vigila VRAM)"; $lblKvTip.ForeColor = [Drawing.Color]::Gray
$lblKvTip.Location = New-Object Drawing.Point(370, 128); $lblKvTip.Size = New-Object Drawing.Size(280, 26); $lblKvTip.Font = New-Object Drawing.Font("Segoe UI", 8)
$pnlInner.Controls.Add($lblKvTip)

# ── KV Cache Draft selector (MTP: cache separado del contexto draft) ──
$lblKvD = New-Object Windows.Forms.Label
$lblKvD.Text = "KV Draft (MTP):"; $lblKvD.Location = New-Object Drawing.Point(15, 170); $lblKvD.AutoSize = $true; $lblKvD.ForeColor = [Drawing.Color]::LightGoldenrodYellow
$pnlInner.Controls.Add($lblKvD)

$cKvD = New-Object Windows.Forms.ComboBox
$cKvD.Location = New-Object Drawing.Point(160, 168); $cKvD.Width = 200; $cKvD.DropDownStyle = "DropDownList"
$cKvD.BackColor = [Drawing.Color]::FromArgb(50, 50, 50); $cKvD.ForeColor = [Drawing.Color]::LightGoldenrodYellow; $cKvD.FlatStyle = "Flat"
@("Sin flag (binario=f16)", "q4_0", "f16", "q8_0", "bf16") | ForEach-Object { $cKvD.Items.Add($_) | Out-Null }
$cKvD.SelectedIndex = 0
$pnlInner.Controls.Add($cKvD)

$lblKvDTip = New-Object Windows.Forms.Label
$lblKvDTip.Text = "KV del contexto draft MTP. Default = f16 del motor. q4_0: -75% VRAM, probado."
$lblKvDTip.ForeColor = [Drawing.Color]::Gray
$lblKvDTip.Location = New-Object Drawing.Point(370, 168); $lblKvDTip.Size = New-Object Drawing.Size(520, 30); $lblKvDTip.Font = New-Object Drawing.Font("Segoe UI", 8)
$pnlInner.Controls.Add($lblKvDTip)

# ── MTP toggle (auto-detectado por metadata del modelo, override manual) ──
$chkMtp = New-Object Windows.Forms.CheckBox
$chkMtp.Text = "MTP (draft-mtp n=2)"; $chkMtp.Checked = $true
$chkMtp.Location = New-Object Drawing.Point(15, 205); $chkMtp.AutoSize = $true
$chkMtp.ForeColor = [Drawing.Color]::LimeGreen
$chkMtp.Font = New-Object Drawing.Font("Segoe UI", 9, [Drawing.FontStyle]::Bold); $pnlInner.Controls.Add($chkMtp)

$lblMtpTip = New-Object Windows.Forms.Label
$lblMtpTip.Text = "Auto-detectado por el nombre del modelo (MTP en archivo o carpeta)."
$lblMtpTip.ForeColor = [Drawing.Color]::Gray
$lblMtpTip.Location = New-Object Drawing.Point(200, 205); $lblMtpTip.Size = New-Object Drawing.Size(400, 20); $lblMtpTip.Font = New-Object Drawing.Font("Segoe UI", 8)
$pnlInner.Controls.Add($lblMtpTip)

# ── MTP Draft Tokens (--draft-max): tokens por draft, 2/3/4 ──
$lblMtpMax = New-Object Windows.Forms.Label
$lblMtpMax.Text = "Draft Tokens:"; $lblMtpMax.Location = New-Object Drawing.Point(500, 235); $lblMtpMax.AutoSize = $true; $lblMtpMax.ForeColor = [Drawing.Color]::LightGoldenrodYellow
$pnlInner.Controls.Add($lblMtpMax)
$cMtpMax = New-Object Windows.Forms.ComboBox
$cMtpMax.Location = New-Object Drawing.Point(600, 233); $cMtpMax.Width = 150; $cMtpMax.DropDownStyle = "DropDownList"
$cMtpMax.BackColor = [Drawing.Color]::FromArgb(50, 50, 50); $cMtpMax.ForeColor = [Drawing.Color]::LightGoldenrodYellow; $cMtpMax.FlatStyle = "Flat"
@("2 (binario=2)", "3 (Preset Qwen4/PrismML)", "4") | ForEach-Object { $cMtpMax.Items.Add($_) | Out-Null }
$cMtpMax.SelectedIndex = 0
$pnlInner.Controls.Add($cMtpMax)
$lblMtpMaxTip = New-Object Windows.Forms.Label
$lblMtpMaxTip.Text = "--draft-max: 3 = balance (PrismML)"
$lblMtpMaxTip.ForeColor = [Drawing.Color]::Gray
$lblMtpMaxTip.Location = New-Object Drawing.Point(760, 233); $lblMtpMaxTip.Size = New-Object Drawing.Size(180, 20); $lblMtpMaxTip.Font = New-Object Drawing.Font("Segoe UI", 8)
$pnlInner.Controls.Add($lblMtpMaxTip)

# ── MTP Draft P-Min (--draft-p-min): umbral de confianza del draft ──
$lblMtpPMin = New-Object Windows.Forms.Label
$lblMtpPMin.Text = "Draft P-Min:"; $lblMtpPMin.Location = New-Object Drawing.Point(500, 265); $lblMtpPMin.AutoSize = $true; $lblMtpPMin.ForeColor = [Drawing.Color]::LightGoldenrodYellow
$pnlInner.Controls.Add($lblMtpPMin)
$cMtpPMin = New-Object Windows.Forms.ComboBox
$cMtpPMin.Location = New-Object Drawing.Point(600, 263); $cMtpPMin.Width = 150; $cMtpPMin.DropDownStyle = "DropDownList"
$cMtpPMin.BackColor = [Drawing.Color]::FromArgb(50, 50, 50); $cMtpPMin.ForeColor = [Drawing.Color]::LightGoldenrodYellow; $cMtpPMin.FlatStyle = "Flat"
@("0.00 (binario=0.00)", "0.05", "0.10 (Recomendado PrismML)", "0.20") | ForEach-Object { $cMtpPMin.Items.Add($_) | Out-Null }
$cMtpPMin.SelectedIndex = 0
$pnlInner.Controls.Add($cMtpPMin)
$lblMtpPMinTip = New-Object Windows.Forms.Label
$lblMtpPMinTip.Text = "--draft-p-min: 0.10 = recomendado"
$lblMtpPMinTip.ForeColor = [Drawing.Color]::Gray
$lblMtpPMinTip.Location = New-Object Drawing.Point(760, 263); $lblMtpPMinTip.Size = New-Object Drawing.Size(180, 20); $lblMtpPMinTip.Font = New-Object Drawing.Font("Segoe UI", 8)
$pnlInner.Controls.Add($lblMtpPMinTip)

# ── DFlash toggle (Muse Glimmer: draft-dflash n=15 + drafter propio) ──
$chkDflash = New-Object Windows.Forms.CheckBox
$chkDflash.Text = "DFlash (Muse Glimmer)"; $chkDflash.Checked = $false
$chkDflash.Location = New-Object Drawing.Point(15, 235); $chkDflash.AutoSize = $true
$chkDflash.ForeColor = [Drawing.Color]::Cyan
$chkDflash.Font = New-Object Drawing.Font("Segoe UI", 9, [Drawing.FontStyle]::Bold); $pnlInner.Controls.Add($chkDflash)

$lblDflashPath = New-Object Windows.Forms.Label
$lblDflashPath.Text = "Drafter: no detectado"
$lblDflashPath.ForeColor = [Drawing.Color]::DarkGray
$lblDflashPath.Location = New-Object Drawing.Point(200, 235); $lblDflashPath.Size = New-Object Drawing.Size(280, 20); $lblDflashPath.Font = New-Object Drawing.Font("Segoe UI", 8)
$pnlInner.Controls.Add($lblDflashPath)

# ── DSpark toggle (Inkling 2 DSpark: draft-dspark n=3 + drafter propio) ──
$chkDspark = New-Object Windows.Forms.CheckBox
$chkDspark.Text = "DSpark (speculative decode)"
$chkDspark.Checked = $false
$chkDspark.Enabled = $false
$chkDspark.Location = New-Object Drawing.Point(15, 265)
$chkDspark.AutoSize = $true
$chkDspark.ForeColor = [Drawing.Color]::Orange
$chkDspark.Font = New-Object Drawing.Font("Segoe UI", 9, [Drawing.FontStyle]::Bold)
$pnlInner.Controls.Add($chkDspark)

$lblDsparkPath = New-Object Windows.Forms.Label
$lblDsparkPath.Text = "DSpark: no detectado"
$lblDsparkPath.ForeColor = [Drawing.Color]::DarkGray
$lblDsparkPath.Location = New-Object Drawing.Point(200, 265); $lblDsparkPath.Size = New-Object Drawing.Size(280, 20); $lblDsparkPath.Font = New-Object Drawing.Font("Segoe UI", 8)
$pnlInner.Controls.Add($lblDsparkPath)

# ── Visión / MMProj toggle (Analizador de Imagen) ──
$chkMmproj = New-Object Windows.Forms.CheckBox
$chkMmproj.Text = "Analizador de Imagen (MMProj / Visión)"
$chkMmproj.Checked = $false
$chkMmproj.Enabled = $false
$chkMmproj.Location = New-Object Drawing.Point(15, 295); $chkMmproj.AutoSize = $true
$chkMmproj.ForeColor = [Drawing.Color]::Magenta
$chkMmproj.Font = New-Object Drawing.Font("Segoe UI", 9, [Drawing.FontStyle]::Bold); $pnlInner.Controls.Add($chkMmproj)

$lblMmprojPath = New-Object Windows.Forms.Label
$lblMmprojPath.Text = "MMProj: No disponible en la carpeta"
$lblMmprojPath.ForeColor = [Drawing.Color]::DarkGray
$lblMmprojPath.Location = New-Object Drawing.Point(310, 295); $lblMmprojPath.Size = New-Object Drawing.Size(560, 20); $lblMmprojPath.Font = New-Object Drawing.Font("Segoe UI", 8)
$pnlInner.Controls.Add($lblMmprojPath)

# ── Persistencia de Configuración Individual por Modelo ──
$PROFILE_FILE = Join-Path (Split-Path $LAUNCH_STATE) "model_profiles.json"
$script:MODEL_PROFILES = @{}
if (Test-Path $PROFILE_FILE) {
    try {
        $jsonP = Get-Content $PROFILE_FILE -Raw | ConvertFrom-Json
        foreach ($prop in $jsonP.PSObject.Properties) {
            $script:MODEL_PROFILES[$prop.Name] = $prop.Value
        }
    }
    catch {}
}
$script:LAST_MODEL_PATH = ""

function Save-CurrentModelProfile($mPath) {
    if (-not $mPath) { return }
    $inv = [System.Globalization.CultureInfo]::InvariantCulture
    $prof = @{
        ctx               = $cCtx.SelectedIndex
        ngl               = $cGpu.SelectedIndex
        np                = $cPar.SelectedIndex
        ub                = $cBat.SelectedIndex
        kv                = $cKv.SelectedIndex
        kvD               = $cKvD.SelectedIndex
        mtp               = $chkMtp.Checked
        draftMax          = $cMtpMax.SelectedIndex
        draftPMin         = $cMtpPMin.SelectedIndex
        dflash            = $chkDflash.Checked
        dspark            = $chkDspark.Checked
        mmproj            = $chkMmproj.Checked
        temp              = (($sTemp.Track.Value * $sTemp.Step).ToString($sTemp.Format, $inv)).Replace(',', '.')
        topP              = (($sTopP.Track.Value * $sTopP.Step).ToString($sTopP.Format, $inv)).Replace(',', '.')
        topK              = (($sTopK.Track.Value * $sTopK.Step).ToString($sTopK.Format, $inv)).Replace(',', '.')
        minP              = (($sMinP.Track.Value * $sMinP.Step).ToString($sMinP.Format, $inv)).Replace(',', '.')
        presenceP         = (($sPresence.Track.Value * $sPresence.Step).ToString($sPresence.Format, $inv)).Replace(',', '.')
        repeatP           = (($sRepeat.Track.Value * $sRepeat.Step).ToString($sRepeat.Format, $inv)).Replace(',', '.')
        threads           = if ($cThreads.SelectedIndex -eq 0) { "Default" } else { [string]$cThreads.SelectedItem }
        cpuMoeEnabled     = $chkCpuMoe.Checked
        cpuMoe            = $txtCpuMoe.Text.Trim()
        loadMode          = if ($cLoadMode.SelectedIndex -eq 0) { "Default" } else { [string]$cLoadMode.SelectedItem }
        lazyMode          = if ($cLazyMode.SelectedIndex -eq 0) { "Default" } else { [string]$cLazyMode.SelectedItem }
        overrideTensor    = $txtOverrideTensor.Text.Trim()
        moeCacheMib       = $txtMoeCache.Text.Trim()
        reasoning         = if ($cReasoning.SelectedIndex -eq 0) { "auto" } else { [string]$cReasoning.SelectedItem }
        reasoningPreserve = $chkReasoningPreserve.Checked
        reasoningFormat   = if ($cReasoningFormat.SelectedIndex -eq 0) { "auto" } else { [string]$cReasoningFormat.SelectedItem }
        reasoningBudget   = $txtReasoningBudget.Text.Trim()
    }
    $script:MODEL_PROFILES[$mPath] = $prof
    try {
        $script:MODEL_PROFILES | ConvertTo-Json -Depth 5 | Out-File $PROFILE_FILE -Force -Encoding utf8
    }
    catch {}
}

function Apply-Qwen4_35B_IQ4XS_Defaults {
    $cCtx.SelectedIndex = 2     # 131072 (128K)
    $cGpu.SelectedIndex = 0     # 99
    $cPar.SelectedIndex = 0     # 1
    $cBat.SelectedIndex = 5     # 1024
    $cKv.SelectedIndex = 0      # q4_0
    $cKvD.SelectedIndex = 0     # Sin flag (binario=f16)
    $chkMtp.Checked = $false    # MTP OFF (mas estable y +TG en IQ4_XS)
    $cMtpMax.SelectedIndex = 1  # 3 (DRAFT_NMAX=3 si se enciende)
    $cMtpPMin.SelectedIndex = 0 # 0.00
    $chkDflash.Checked = $false
    $chkDspark.Checked = $false
    $chkMmproj.Checked = $false # Vision OFF
    if ($sTemp) {
        $sTemp.Track.Value = [int](0.7 / $sTemp.Step); $sTemp.Lbl.Text = "0.7"
        $sTopP.Track.Value = [int](0.95 / $sTopP.Step); $sTopP.Lbl.Text = "0.95"
        $sTopK.Track.Value = [int](20 / $sTopK.Step); $sTopK.Lbl.Text = "20"
        $sMinP.Track.Value = [int](0.0 / $sMinP.Step); $sMinP.Lbl.Text = "0.00"
        $sPresence.Track.Value = [int](0.0 / $sPresence.Step); $sPresence.Lbl.Text = "0.0"
        $sRepeat.Track.Value = [int](1.0 / $sRepeat.Step); $sRepeat.Lbl.Text = "1.00"
    }
    if ($cThreads) { $cThreads.SelectedItem = "12" }
    if ($chkCpuMoe) { $chkCpuMoe.Checked = $true; $txtCpuMoe.Text = "14" }
    if ($cLoadMode) { $cLoadMode.SelectedItem = "mmap" }
    if ($cLazyMode) { $cLazyMode.SelectedItem = "on" }
    if ($txtOverrideTensor) { $txtOverrideTensor.Text = "per_layer_token_embd=CPU" }
    if ($txtMoeCache) { $txtMoeCache.Text = "0" }
    if ($cReasoning) { $cReasoning.SelectedItem = "on" }
    if ($chkReasoningPreserve) { $chkReasoningPreserve.Checked = $true }
    if ($cReasoningFormat) { $cReasoningFormat.SelectedItem = "deepseek" }
    if ($txtReasoningBudget) { $txtReasoningBudget.Text = "2048" }
    if ($lblPresetInfo) {
        $lblPresetInfo.Text = "Preset recomendado activo: Qwen4-35B-A3B IQ4_XS (flags explicitos: -c 131072 -ngl 99 --n-cpu-moe 14 MTP=OFF -ub 1024 --moe-cache-mib 0 --temp 0.7 --reasoning-budget 2048)"
        $lblPresetInfo.ForeColor = [Drawing.Color]::LimeGreen
    }
}

function Apply-Qwen4_35B_IQ3_Defaults {
    $cCtx.SelectedIndex = 2     # 131072 (128K)
    $cGpu.SelectedIndex = 0     # 99
    $cPar.SelectedIndex = 0     # 1
    $cBat.SelectedIndex = 5     # 1024
    $cKv.SelectedIndex = 0      # q4_0
    $cKvD.SelectedIndex = 0     # Sin flag (binario=f16)
    $chkMtp.Checked = $true     # MTP ON (--spec-type draft-mtp)
    $cMtpMax.SelectedIndex = 1  # 3 (--spec-draft-n-max 3)
    $cMtpPMin.SelectedIndex = 0 # 0.00
    $chkDflash.Checked = $false
    $chkDspark.Checked = $false
    $chkMmproj.Checked = $false # Vision OFF
    if ($sTemp) {
        $sTemp.Track.Value = [int](1.0 / $sTemp.Step); $sTemp.Lbl.Text = "1.0"
        $sTopP.Track.Value = [int](0.95 / $sTopP.Step); $sTopP.Lbl.Text = "0.95"
        $sTopK.Track.Value = [int](20 / $sTopK.Step); $sTopK.Lbl.Text = "20"
        $sMinP.Track.Value = [int](0.0 / $sMinP.Step); $sMinP.Lbl.Text = "0.00"
        $sPresence.Track.Value = [int](0.0 / $sPresence.Step); $sPresence.Lbl.Text = "0.0"
        $sRepeat.Track.Value = [int](1.0 / $sRepeat.Step); $sRepeat.Lbl.Text = "1.00"
    }
    if ($cThreads) { $cThreads.SelectedItem = "12" }
    if ($chkCpuMoe) { $chkCpuMoe.Checked = $true; $txtCpuMoe.Text = "10" }
    if ($cLoadMode) { $cLoadMode.SelectedItem = "mmap" }
    if ($cLazyMode) { $cLazyMode.SelectedItem = "on" }
    if ($txtOverrideTensor) { $txtOverrideTensor.Text = "per_layer_token_embd=CPU" }
    if ($txtMoeCache) { $txtMoeCache.Text = "auto" }
    if ($cReasoning) { $cReasoning.SelectedItem = "on" }
    if ($chkReasoningPreserve) { $chkReasoningPreserve.Checked = $true }
    if ($cReasoningFormat) { $cReasoningFormat.SelectedItem = "deepseek" }
    if ($txtReasoningBudget) { $txtReasoningBudget.Text = "512" }
    if ($lblPresetInfo) {
        $lblPresetInfo.Text = "Preset recomendado activo: Qwen4-35B-A3B IQ3 (flags explicitos: -c 131072 -ngl 99 --n-cpu-moe 10 MTP=ON n=3 -ub 1024 --moe-cache-mib auto --temp 1.0 --reasoning-budget 512)"
        $lblPresetInfo.ForeColor = [Drawing.Color]::Cyan
    }
}

function Apply-Qwen38_27B_IQ3_Defaults {
    $cCtx.SelectedIndex = 2     # 131072 (128K)
    $cGpu.SelectedIndex = 0     # 99
    $cPar.SelectedIndex = 0     # 1
    $cBat.SelectedIndex = 0     # Sin flag (binario=512)
    $cKv.SelectedIndex = 0      # q4_0
    $cKvD.SelectedIndex = 0     # Sin flag (binario=f16)
    $chkMtp.Checked = $true     # MTP ON (--spec-type draft-mtp)
    $cMtpMax.SelectedIndex = 0  # 2 (--spec-draft-n-max 2)
    $cMtpPMin.SelectedIndex = 0 # 0.00
    $chkDflash.Checked = $false
    $chkDspark.Checked = $false
    $chkMmproj.Checked = $false # Vision OFF
    if ($sTemp) {
        $sTemp.Track.Value = [int](0.4 / $sTemp.Step); $sTemp.Lbl.Text = "0.4"
        $sTopP.Track.Value = [int](0.95 / $sTopP.Step); $sTopP.Lbl.Text = "0.95"
        $sTopK.Track.Value = [int](20 / $sTopK.Step); $sTopK.Lbl.Text = "20"
        $sMinP.Track.Value = [int](0.0 / $sMinP.Step); $sMinP.Lbl.Text = "0.00"
        $sPresence.Track.Value = [int](0.0 / $sPresence.Step); $sPresence.Lbl.Text = "0.0"
        $sRepeat.Track.Value = [int](1.0 / $sRepeat.Step); $sRepeat.Lbl.Text = "1.00"
    }
    if ($cThreads) { $cThreads.SelectedIndex = 0 }
    if ($chkCpuMoe) { $chkCpuMoe.Checked = $false; $txtCpuMoe.Text = "14" }
    if ($cLoadMode) { $cLoadMode.SelectedIndex = 0 }
    if ($cLazyMode) { $cLazyMode.SelectedIndex = 0 }
    if ($txtOverrideTensor) { $txtOverrideTensor.Text = "" }
    if ($txtMoeCache) { $txtMoeCache.Text = "" }
    if ($cReasoning) { $cReasoning.SelectedIndex = 0 } # auto (Sin flag)
    if ($chkReasoningPreserve) { $chkReasoningPreserve.Checked = $true }
    if ($cReasoningFormat) { $cReasoningFormat.SelectedItem = "deepseek" }
    if ($txtReasoningBudget) { $txtReasoningBudget.Text = "512" }
    if ($lblPresetInfo) {
        $lblPresetInfo.Text = if ($script:UI_LANG -eq "en") {
            "Recommended preset active: Qwen3.8-27B IQ3 (explicit flags: -c 131072 -ngl 99 -ctk/-ctv q4_0 MTP=ON n=2 --temp 0.4 --reasoning-format deepseek --reasoning-budget 512; -b/-ub no flag)"
        } else {
            "Preset recomendado activo: Qwen3.8-27B IQ3 (flags explicitos: -c 131072 -ngl 99 -ctk/-ctv q4_0 MTP=ON n=2 --temp 0.4 --reasoning-format deepseek --reasoning-budget 512; -b/-ub sin flag)"
        }
        $lblPresetInfo.ForeColor = [Drawing.Color]::Yellow
    }
}

function Load-ModelProfile($mPath) {
    if (-not $mPath) { return }
    $isQwen4_35B = ($mPath -match "qwen4[-_ ]?35b[-_ ]?a3b")
    $isQwen4_35B_IQ4XS = ($isQwen4_35B -and ($mPath -match "iq4[_-]?xs"))
    $isQwen4_35B_IQ3 = ($isQwen4_35B -and ($mPath -match "iq3"))
    $isQwen38_27B_IQ3 = ($mPath -match "qwen3\.?8[-_ ]?27b") -and ($mPath -match "iq3")
    # Reset TODOS los selectores a estado base (sin flag = usa valor del binario)
    $cMtpMax.SelectedIndex = 0
    $cMtpPMin.SelectedIndex = 0
    $cBat.SelectedIndex = 0
    $cKvD.SelectedIndex = 0
    if ($sMinP) { $sMinP.Track.Value = [int](0.0 / $sMinP.Step); $sMinP.Lbl.Text = "0.00" }
    if ($cThreads) { $cThreads.SelectedIndex = 0 }
    if ($chkCpuMoe) { $chkCpuMoe.Checked = $false; $txtCpuMoe.Text = "14" }
    if ($cLoadMode) { $cLoadMode.SelectedIndex = 0 }
    if ($cLazyMode) { $cLazyMode.SelectedIndex = 0 }
    if ($txtOverrideTensor) { $txtOverrideTensor.Text = "" }
    if ($txtMoeCache) { $txtMoeCache.Text = "" }
    if ($cReasoning) { $cReasoning.SelectedIndex = 0 }
    if ($chkReasoningPreserve) { $chkReasoningPreserve.Checked = $true }
    if ($cReasoningFormat) { $cReasoningFormat.SelectedIndex = 0 }
    if ($txtReasoningBudget) { $txtReasoningBudget.Text = "512" }
    if ($lblPresetInfo) {
        $lblPresetInfo.Text = "Modo: Perfil guardado / Configuracion generica (los campos 'Sin flag' usan el valor por defecto del binario)"
        $lblPresetInfo.ForeColor = [Drawing.Color]::LightGray
    }

    if ($script:MODEL_PROFILES.ContainsKey($mPath)) {
        $p = $script:MODEL_PROFILES[$mPath]
        if ($isQwen4_35B_IQ4XS) { Apply-Qwen4_35B_IQ4XS_Defaults }
        elseif ($isQwen4_35B_IQ3) { Apply-Qwen4_35B_IQ3_Defaults }
        elseif ($isQwen38_27B_IQ3) { Apply-Qwen38_27B_IQ3_Defaults }
        if ($null -ne $p.ctx) { $cCtx.SelectedIndex = [int]$p.ctx }
        if ($null -ne $p.ngl) { $cGpu.SelectedIndex = [int]$p.ngl }
        if ($null -ne $p.np) { $cPar.SelectedIndex = [int]$p.np }
        if ($null -ne $p.ub) { $cBat.SelectedIndex = [int]$p.ub }
        if ($null -ne $p.kv) { $cKv.SelectedIndex = [int]$p.kv }
        if ($null -ne $p.kvD) { $cKvD.SelectedIndex = [int]$p.kvD }
        if ($null -ne $p.mtp) { $chkMtp.Checked = [bool]$p.mtp }
        if ($null -ne $p.draftMax) { $cMtpMax.SelectedIndex = [int]$p.draftMax }
        if ($null -ne $p.draftPMin) { $cMtpPMin.SelectedIndex = [int]$p.draftPMin }
        if ($null -ne $p.dflash) { $chkDflash.Checked = [bool]$p.dflash }
        if ($null -ne $p.dspark) { $chkDspark.Checked = ([bool]$p.dspark -and $chkDspark.Enabled) }
        if ($null -ne $p.mmproj -and $chkMmproj.Enabled) { $chkMmproj.Checked = [bool]$p.mmproj } else { $chkMmproj.Checked = $false }
        if ($null -ne $p.temp -and $sTemp) {
            $val = [double]$p.temp
            $sTemp.Track.Value = [int]($val / $sTemp.Step); $sTemp.Lbl.Text = $val.ToString($sTemp.Format, [System.Globalization.CultureInfo]::InvariantCulture)
        }
        if ($null -ne $p.topP -and $sTopP) {
            $val = [double]$p.topP
            $sTopP.Track.Value = [int]($val / $sTopP.Step); $sTopP.Lbl.Text = $val.ToString($sTopP.Format, [System.Globalization.CultureInfo]::InvariantCulture)
        }
        if ($null -ne $p.topK -and $sTopK) {
            $val = [double]$p.topK
            $sTopK.Track.Value = [int]($val / $sTopK.Step); $sTopK.Lbl.Text = $val.ToString($sTopK.Format, [System.Globalization.CultureInfo]::InvariantCulture)
        }
        if ($null -ne $p.minP -and $sMinP) {
            $val = [double]$p.minP
            $sMinP.Track.Value = [int]($val / $sMinP.Step); $sMinP.Lbl.Text = $val.ToString($sMinP.Format, [System.Globalization.CultureInfo]::InvariantCulture)
        }
        $presVal = if ($null -ne $p.presenceP) { $p.presenceP } elseif ($null -ne $p.presence) { $p.presence } else { $null }
        if ($null -ne $presVal -and $sPresence) {
            $val = [double]$presVal
            $sPresence.Track.Value = [int]($val / $sPresence.Step); $sPresence.Lbl.Text = $val.ToString($sPresence.Format, [System.Globalization.CultureInfo]::InvariantCulture)
        }
        $repVal = if ($null -ne $p.repeatP) { $p.repeatP } elseif ($null -ne $p.repeat) { $p.repeat } else { $null }
        if ($null -ne $repVal -and $sRepeat) {
            $val = [double]$repVal
            $sRepeat.Track.Value = [int]($val / $sRepeat.Step); $sRepeat.Lbl.Text = $val.ToString($sRepeat.Format, [System.Globalization.CultureInfo]::InvariantCulture)
        }
        if ($null -ne $p.threads -and $cThreads) {
            if ($p.threads -eq "Default" -or $p.threads -like "Sin flag*") { $cThreads.SelectedIndex = 0 } else { $cThreads.SelectedItem = [string]$p.threads }
        }
        if ($null -ne $p.cpuMoeEnabled -and $chkCpuMoe) { $chkCpuMoe.Checked = [bool]$p.cpuMoeEnabled }
        if ($null -ne $p.cpuMoe -and $txtCpuMoe) { $txtCpuMoe.Text = [string]$p.cpuMoe }
        if ($null -ne $p.loadMode -and $cLoadMode) {
            if ($p.loadMode -eq "Default" -or $p.loadMode -like "Sin flag*") { $cLoadMode.SelectedIndex = 0 } else { $cLoadMode.SelectedItem = [string]$p.loadMode }
        }
        if ($null -ne $p.lazyMode -and $cLazyMode) {
            if ($p.lazyMode -eq "Default" -or $p.lazyMode -like "Sin flag*") { $cLazyMode.SelectedIndex = 0 } else { $cLazyMode.SelectedItem = [string]$p.lazyMode }
        }
        if ($null -ne $p.overrideTensor -and $txtOverrideTensor) { $txtOverrideTensor.Text = [string]$p.overrideTensor }
        if ($null -ne $p.moeCacheMib -and $txtMoeCache) { $txtMoeCache.Text = [string]$p.moeCacheMib }
        if ($null -ne $p.reasoning -and $cReasoning) {
            if ($p.reasoning -eq "auto" -or $p.reasoning -like "auto*") { $cReasoning.SelectedIndex = 0 } else { $cReasoning.SelectedItem = [string]$p.reasoning }
        }
        if ($null -ne $p.reasoningPreserve -and $chkReasoningPreserve) { $chkReasoningPreserve.Checked = [bool]$p.reasoningPreserve }
        if ($null -ne $p.reasoningFormat -and $cReasoningFormat) {
            if ($p.reasoningFormat -eq "auto" -or $p.reasoningFormat -like "auto*") { $cReasoningFormat.SelectedIndex = 0 } else { $cReasoningFormat.SelectedItem = [string]$p.reasoningFormat }
        }
        if ($null -ne $p.reasoningBudget -and $txtReasoningBudget) { $txtReasoningBudget.Text = [string]$p.reasoningBudget }
    }
    elseif ($isQwen4_35B_IQ4XS) {
        Apply-Qwen4_35B_IQ4XS_Defaults
    }
    elseif ($isQwen4_35B_IQ3) {
        Apply-Qwen4_35B_IQ3_Defaults
    }
    elseif ($isQwen38_27B_IQ3) {
        Apply-Qwen38_27B_IQ3_Defaults
    }
    else {
        # Configuración por defecto inteligente: 128K contexto, q4_0 KV, Drafter activo si existe
        $cCtx.SelectedIndex = 2 # 131072 (128K)
        $cKv.SelectedIndex = 0  # q4_0
        $isMuse = Get-MuseCapable $mPath
        $isMtp = Get-MtpCapable $mPath
        $hasDflash = [bool](Get-DflashPath $mPath)
        $chkMtp.Checked = ($isMtp -and -not $isMuse -and -not $hasDflash)
        $chkDflash.Checked = ($isMuse -or $hasDflash)
        $chkMmproj.Checked = $false
        $isInkling = ($mPath -like "*Inkling*")
        # Ternary-Bonsai (prism-ml): Q2_0 stock llama.cpp, SIN MTP (la version Q2_0 no trae draft head).
        # MTP solo se activa si el archivo del modelo trae MTP (detectado por Get-MtpCapable).
        $isBonsai = ($mPath -like "*Bonsai*" -or $mPath -like "*Ternary*" -or $mPath -like "*prism-ml*")
        if ($isInkling) {
            $chkMtp.Checked = $false # Inkling-2 no soporta MTP en este binario
            $chkDflash.Checked = $false
            # IMPORTANTE: NO se fuerzan ctx/kv/ub/dspark ac\u00e1.
            # Se respeta el perfil guardado en model_profiles.json (ctx, kv, ub, dspark).
            $cKvD.SelectedIndex = 0 # Default (sin setear)
            if ($sTemp) {
                # Sampling oficial recomendado por Unsloth para Inkling-2: temp 1.0 / top_p 1.0 / top_k 0 / min_p 0.0
                $sTemp.Track.Value = [int](1.0 / $sTemp.Step); $sTemp.Lbl.Text = "1.0"
                $sTopK.Track.Value = [int](0 / $sTopK.Step); $sTopK.Lbl.Text = "0"
                $sTopP.Track.Value = [int](1.0 / $sTopP.Step); $sTopP.Lbl.Text = "1.00"
                $sMinP.Track.Value = [int](0.0 / $sMinP.Step); $sMinP.Lbl.Text = "0.00"
            }
        }
        elseif ($isBonsai) {
            # Ternary-Bonsai 2.5 27B (Q2_0, 5.93 GB, 1.76 bits/weight, Qwen3.8-27B hybrid-attention)
            # - MTP: ON solo si el archivo trae draft head (Get-MtpCapable); la version Q2_0 no lo trae -> OFF
            # - DFlash/DSpark OFF (no aplica a ternary)
            # - ctx 32K + ngl 99 (100% GPU, cabe holgado en 16GB VRAM: modelo 5.93 GB)
            # - KV q4_0 (default, recomendado)
            # - Sampling thinking mode (model card): temp 1.0 / top_p 0.95 / top_k 20 / min_p 0.0
            # - Reasoning xhigh (default; "low reasoning effort is not supported")
            $chkMtp.Checked = [bool](Get-MtpCapable $mPath)  # ON si trae MTP, OFF si no (Q2_0)
            $chkDflash.Checked = $false
            $chkDspark.Checked = $false
            $chkMmproj.Checked = $false
            $cCtx.SelectedIndex = 0 # 32K (seguro 16GB VRAM; el modelo soporta hasta 262K)
            $cGpu.SelectedIndex = 0 # 99 - Max FPS (todas las capas en GPU)
            $cBat.SelectedIndex = 0 # Default uBatch
            $cKv.SelectedIndex = 0  # q4_0 (Recomendado)
            $cKvD.SelectedIndex = 0 # Default (sin setear)
            if ($sTemp) {
                # Sampling thinking mode (model card Ternary-Bonsai 2.5)
                $sTemp.Track.Value = [int](1.0 / $sTemp.Step); $sTemp.Lbl.Text = "1.0"
                $sTopK.Track.Value = [int](20 / $sTopK.Step); $sTopK.Lbl.Text = "20"
                $sTopP.Track.Value = [int](0.95 / $sTopP.Step); $sTopP.Lbl.Text = "0.95"
            }
        }
        elseif ($isMuse -and $sTemp) {
            $sTemp.Track.Value = [int](1.0 / $sTemp.Step); $sTemp.Lbl.Text = "1.0"
            $sTopK.Track.Value = [int](64 / $sTopK.Step); $sTopK.Lbl.Text = "64"
            $sTopP.Track.Value = [int](0.95 / $sTopP.Step); $sTopP.Lbl.Text = "0.95"
        }
        elseif ($sTemp) {
            $sTemp.Track.Value = [int](0.4 / $sTemp.Step); $sTemp.Lbl.Text = "0.4"
            $sTopK.Track.Value = [int](20 / $sTopK.Step); $sTopK.Lbl.Text = "20"
            $sTopP.Track.Value = [int](0.95 / $sTopP.Step); $sTopP.Lbl.Text = "0.95"
        }
    }
}

# Al seleccionar un modelo en la grilla, guardar el perfil anterior y cargar el nuevo
$dgv.Add_SelectionChanged({
        if ($dgv.SelectedRows.Count -gt 0) {
            $selPath = $dgv.SelectedRows[0].Cells[6].Value
            if ($selPath -and $selPath -ne $script:LAST_MODEL_PATH) {
                if ($script:LAST_MODEL_PATH) { Save-CurrentModelProfile $script:LAST_MODEL_PATH }
                $script:LAST_MODEL_PATH = $selPath
                $dr = Get-DflashPath $selPath
                if ($dr) {
                    $lblDflashPath.Text = "Drafter: $(Split-Path $dr -Leaf)"
                    $lblDflashPath.ForeColor = [Drawing.Color]::Cyan
                }
                else {
                    $lblDflashPath.Text = "Drafter: no detectado o integrado en el modelo"
                    $lblDflashPath.ForeColor = [Drawing.Color]::DarkGray
                }
                Set-DsparkState $selPath
                $mm = Get-MmprojPath $selPath
                if ($mm) {
                    $chkMmproj.Enabled = $true
                    $lblMmprojPath.Text = "MMProj detectado: $(Split-Path $mm -Leaf)"
                    $lblMmprojPath.ForeColor = [Drawing.Color]::LimeGreen
                }
                else {
                    $chkMmproj.Enabled = $false
                    $chkMmproj.Checked = $false
                    $lblMmprojPath.Text = "MMProj: No disponible en la carpeta"
                    $lblMmprojPath.ForeColor = [Drawing.Color]::DarkGray
                }
                Load-ModelProfile $selPath
                if (Get-Command Refresh-SavedPresets -ErrorAction SilentlyContinue) { Refresh-SavedPresets $selPath }
            }
        }
    })

# Sincronizar estado inicial de la fila 0
if ($dgv.SelectedRows.Count -gt 0) {
    $selPath = $dgv.SelectedRows[0].Cells[6].Value
    if ($selPath) {
        $script:LAST_MODEL_PATH = $selPath
        $mm = Get-MmprojPath $selPath
        if ($mm) {
            $chkMmproj.Enabled = $true
            $lblMmprojPath.Text = "MMProj detectado: $(Split-Path $mm -Leaf)"
            $lblMmprojPath.ForeColor = [Drawing.Color]::LimeGreen
        }
        else {
            $chkMmproj.Enabled = $false
            $chkMmproj.Checked = $false
            $lblMmprojPath.Text = "MMProj: No disponible en la carpeta"
            $lblMmprojPath.ForeColor = [Drawing.Color]::DarkGray
        }
        Set-DsparkState $selPath
        Load-ModelProfile $selPath
    }
}

# ── Opción LAN y Tavily ──
$chkLan = New-Object Windows.Forms.CheckBox
$chkLan.Text = "EXPONER SERVIDOR EN RED LOCAL (LAN)"; $chkLan.Checked = $EXPOSE_LAN
$chkLan.Location = New-Object Drawing.Point(15, 325); $chkLan.AutoSize = $true; $chkLan.ForeColor = [Drawing.Color]::DeepSkyBlue
$chkLan.Font = New-Object Drawing.Font("Segoe UI", 9, [Drawing.FontStyle]::Bold); $pnlInner.Controls.Add($chkLan)

$chkTavily = New-Object Windows.Forms.CheckBox
$chkTavily.Text = "TAVILY WEB SEARCH (MCP)"; $chkTavily.Checked = $TAVILY_KEY_FOUND
$chkTavily.Location = New-Object Drawing.Point(350, 325); $chkTavily.AutoSize = $true
$chkTavily.ForeColor = if ($TAVILY_KEY_FOUND) { [Drawing.Color]::Cyan } else { [Drawing.Color]::DarkGray }
$chkTavily.Font = New-Object Drawing.Font("Segoe UI", 9, [Drawing.FontStyle]::Bold); $pnlInner.Controls.Add($chkTavily)

$lblTavilyKey = New-Object Windows.Forms.Label
$lblTavilyKey.Text = if ($TAVILY_KEY_FOUND) { "API KEY: $TAVILY_KEY_SHORT" } else { "Sin TAVILY_API_KEY en entorno" }
$lblTavilyKey.ForeColor = if ($TAVILY_KEY_FOUND) { [Drawing.Color]::LimeGreen } else { [Drawing.Color]::OrangeRed }
$lblTavilyKey.Location = New-Object Drawing.Point(350, 342); $lblTavilyKey.AutoSize = $true
$lblTavilyKey.Font = New-Object Drawing.Font("Segoe UI", 8); $pnlInner.Controls.Add($lblTavilyKey)

# ── Sampling (todos seteables, defaults = config sagrada testeada) ──
$lblSampling = New-Object Windows.Forms.Label
$lblSampling.Text = "SAMPLING (defaults = config ultra testeada Qwen; ajustar por modelo si hace falta)"; $lblSampling.Location = New-Object Drawing.Point(15, 370); $lblSampling.AutoSize = $true; $lblSampling.ForeColor = [Drawing.Color]::LimeGreen; $lblSampling.Font = New-Object Drawing.Font("Segoe UI", 9, [Drawing.FontStyle]::Bold)
$pnlInner.Controls.Add($lblSampling)

function New-Slider {
    param($title, $x, $y, $min, $max, $val, $step, $format)
    $lbl = New-Object Windows.Forms.Label; $lbl.Text = $title; $lbl.Location = New-Object Drawing.Point($x, $y); $lbl.Width = 130; $lbl.ForeColor = "White"; $pnlInner.Controls.Add($lbl)
    $lblVal = New-Object Windows.Forms.Label; $lblVal.Text = $val.ToString($format); $lblVal.Location = New-Object Drawing.Point(($x + 135), $y); $lblVal.Width = 50; $lblVal.ForeColor = [Drawing.Color]::LimeGreen; $pnlInner.Controls.Add($lblVal)
    $tb = New-Object Windows.Forms.TrackBar; $tb.Location = New-Object Drawing.Point(($x + 190), ($y - 4)); $tb.Width = 180; $tb.Minimum = [int]($min / $step); $tb.Maximum = [int]($max / $step); $tb.TickFrequency = [Math]::Max(1, [int]((($max - $min) / $step) / 10)); $tb.Value = [int]($val / $step); $pnlInner.Controls.Add($tb)
    $tb.Add_Scroll({ $lblVal.Text = ($tb.Value * $step).ToString($format) })
    return @{ Track = $tb; Step = $step; Format = $format; Lbl = $lblVal }
}

$sTemp = New-Slider "Temperature" 15 395 0.0 2.0 0.4 0.1 "0.0"
$sTopP = New-Slider "Top P" 15 435 0.5 1.0 0.95 0.01 "0.00"
$sTopK = New-Slider "Top K" 465 395 1 200 20 1 "0"
$sMinP = New-Slider "Min P" 465 435 0.0 1.0 0.0 0.01 "0.00"
$sPresence = New-Slider "Presence Penalty" 15 475 0.0 2.0 0.0 0.1 "0.0"
$sRepeat = New-Slider "Repeat Penalty" 465 475 1.0 2.0 1.0 0.05 "0.00"

# ── Motor / MoE / Engram ──
$lblMotor = New-Object Windows.Forms.Label
$lblMotor.Text = "MOTOR / MoE / ENGRAM (vacio o 'Sin flag' = no se pasa flag, usa default del binario)"; $lblMotor.Location = New-Object Drawing.Point(15, 515); $lblMotor.AutoSize = $true; $lblMotor.ForeColor = [Drawing.Color]::Cyan; $lblMotor.Font = New-Object Drawing.Font("Segoe UI", 9, [Drawing.FontStyle]::Bold)
$pnlInner.Controls.Add($lblMotor)

$lblThreads = New-Object Windows.Forms.Label; $lblThreads.Text = "Threads (-t):"; $lblThreads.Location = New-Object Drawing.Point(15, 543); $lblThreads.AutoSize = $true; $lblThreads.ForeColor = "White"; $pnlInner.Controls.Add($lblThreads)
$cThreads = New-Object Windows.Forms.ComboBox; $cThreads.Location = New-Object Drawing.Point(110, 540); $cThreads.Width = 155; $cThreads.DropDownStyle = "DropDownList"; $cThreads.BackColor = [Drawing.Color]::FromArgb(50, 50, 50); $cThreads.ForeColor = "White"; $cThreads.FlatStyle = "Flat"
@("Sin flag (binario=auto)", "4", "8", "12", "16", "24", "32") | ForEach-Object { $cThreads.Items.Add($_) | Out-Null }
$cThreads.SelectedIndex = 0; $pnlInner.Controls.Add($cThreads)

$chkCpuMoe = New-Object Windows.Forms.CheckBox; $chkCpuMoe.Text = "CPU MoE (--n-cpu-moe):"; $chkCpuMoe.Location = New-Object Drawing.Point(280, 542); $chkCpuMoe.AutoSize = $true; $chkCpuMoe.ForeColor = [Drawing.Color]::LightGoldenrodYellow; $chkCpuMoe.Font = New-Object Drawing.Font("Segoe UI", 9, [Drawing.FontStyle]::Bold); $pnlInner.Controls.Add($chkCpuMoe)
$txtCpuMoe = New-Object Windows.Forms.TextBox; $txtCpuMoe.Text = "14"; $txtCpuMoe.Location = New-Object Drawing.Point(470, 540); $txtCpuMoe.Width = 55; $txtCpuMoe.BackColor = [Drawing.Color]::FromArgb(50, 50, 50); $txtCpuMoe.ForeColor = [Drawing.Color]::LimeGreen; $pnlInner.Controls.Add($txtCpuMoe)

$lblMoeCache = New-Object Windows.Forms.Label; $lblMoeCache.Text = "MoE Cache MiB:"; $lblMoeCache.Location = New-Object Drawing.Point(540, 543); $lblMoeCache.AutoSize = $true; $lblMoeCache.ForeColor = "White"; $pnlInner.Controls.Add($lblMoeCache)
$txtMoeCache = New-Object Windows.Forms.TextBox; $txtMoeCache.Text = ""; $txtMoeCache.Location = New-Object Drawing.Point(660, 540); $txtMoeCache.Width = 70; $txtMoeCache.BackColor = [Drawing.Color]::FromArgb(50, 50, 50); $txtMoeCache.ForeColor = [Drawing.Color]::LimeGreen; $pnlInner.Controls.Add($txtMoeCache)
$lblMoeCacheTip = New-Object Windows.Forms.Label; $lblMoeCacheTip.Text = "(vacio=sin flag; 0 / auto)"; $lblMoeCacheTip.Location = New-Object Drawing.Point(735, 543); $lblMoeCacheTip.AutoSize = $true; $lblMoeCacheTip.ForeColor = [Drawing.Color]::Gray; $lblMoeCacheTip.Font = New-Object Drawing.Font("Segoe UI", 8); $pnlInner.Controls.Add($lblMoeCacheTip)

$lblLoadMode = New-Object Windows.Forms.Label; $lblLoadMode.Text = "Load Mode:"; $lblLoadMode.Location = New-Object Drawing.Point(15, 578); $lblLoadMode.AutoSize = $true; $lblLoadMode.ForeColor = "White"; $pnlInner.Controls.Add($lblLoadMode)
$cLoadMode = New-Object Windows.Forms.ComboBox; $cLoadMode.Location = New-Object Drawing.Point(110, 575); $cLoadMode.Width = 155; $cLoadMode.DropDownStyle = "DropDownList"; $cLoadMode.BackColor = [Drawing.Color]::FromArgb(50, 50, 50); $cLoadMode.ForeColor = "White"; $cLoadMode.FlatStyle = "Flat"
@("Sin flag (binario=auto)", "mmap", "none") | ForEach-Object { $cLoadMode.Items.Add($_) | Out-Null }
$cLoadMode.SelectedIndex = 0; $pnlInner.Controls.Add($cLoadMode)

$lblLazyMode = New-Object Windows.Forms.Label; $lblLazyMode.Text = "Lazy Mode:"; $lblLazyMode.Location = New-Object Drawing.Point(280, 578); $lblLazyMode.AutoSize = $true; $lblLazyMode.ForeColor = "White"; $pnlInner.Controls.Add($lblLazyMode)
$cLazyMode = New-Object Windows.Forms.ComboBox; $cLazyMode.Location = New-Object Drawing.Point(365, 575); $cLazyMode.Width = 150; $cLazyMode.DropDownStyle = "DropDownList"; $cLazyMode.BackColor = [Drawing.Color]::FromArgb(50, 50, 50); $cLazyMode.ForeColor = "White"; $cLazyMode.FlatStyle = "Flat"
@("Sin flag (binario=off)", "on", "off") | ForEach-Object { $cLazyMode.Items.Add($_) | Out-Null }
$cLazyMode.SelectedIndex = 0; $pnlInner.Controls.Add($cLazyMode)

$lblOt = New-Object Windows.Forms.Label; $lblOt.Text = "Override (-ot):"; $lblOt.Location = New-Object Drawing.Point(530, 578); $lblOt.AutoSize = $true; $lblOt.ForeColor = "White"; $pnlInner.Controls.Add($lblOt)
$txtOverrideTensor = New-Object Windows.Forms.TextBox; $txtOverrideTensor.Text = ""; $txtOverrideTensor.Location = New-Object Drawing.Point(630, 575); $txtOverrideTensor.Width = 245; $txtOverrideTensor.BackColor = [Drawing.Color]::FromArgb(50, 50, 50); $txtOverrideTensor.ForeColor = [Drawing.Color]::Cyan; $pnlInner.Controls.Add($txtOverrideTensor)

# ── Reasoning ──
$lblReas = New-Object Windows.Forms.Label
$lblReas.Text = "REASONING"; $lblReas.Location = New-Object Drawing.Point(15, 615); $lblReas.AutoSize = $true; $lblReas.ForeColor = [Drawing.Color]::Magenta; $lblReas.Font = New-Object Drawing.Font("Segoe UI", 9, [Drawing.FontStyle]::Bold)
$pnlInner.Controls.Add($lblReas)

$lblReasoning = New-Object Windows.Forms.Label; $lblReasoning.Text = "Reasoning:"; $lblReasoning.Location = New-Object Drawing.Point(15, 643); $lblReasoning.AutoSize = $true; $lblReasoning.ForeColor = "White"; $pnlInner.Controls.Add($lblReasoning)
$cReasoning = New-Object Windows.Forms.ComboBox; $cReasoning.Location = New-Object Drawing.Point(95, 640); $cReasoning.Width = 175; $cReasoning.DropDownStyle = "DropDownList"; $cReasoning.BackColor = [Drawing.Color]::FromArgb(50, 50, 50); $cReasoning.ForeColor = "White"; $cReasoning.FlatStyle = "Flat"
@("auto (Sin flag, binario=auto)", "on", "off") | ForEach-Object { $cReasoning.Items.Add($_) | Out-Null }
$cReasoning.SelectedIndex = 0; $pnlInner.Controls.Add($cReasoning)

$chkReasoningPreserve = New-Object Windows.Forms.CheckBox; $chkReasoningPreserve.Text = "--reasoning-preserve"; $chkReasoningPreserve.Checked = $true; $chkReasoningPreserve.Location = New-Object Drawing.Point(285, 642); $chkReasoningPreserve.AutoSize = $true; $chkReasoningPreserve.ForeColor = [Drawing.Color]::LightGoldenrodYellow; $pnlInner.Controls.Add($chkReasoningPreserve)

$lblReasFmt = New-Object Windows.Forms.Label; $lblReasFmt.Text = "Format:"; $lblReasFmt.Location = New-Object Drawing.Point(455, 643); $lblReasFmt.AutoSize = $true; $lblReasFmt.ForeColor = "White"; $pnlInner.Controls.Add($lblReasFmt)
$cReasoningFormat = New-Object Windows.Forms.ComboBox; $cReasoningFormat.Location = New-Object Drawing.Point(510, 640); $cReasoningFormat.Width = 160; $cReasoningFormat.DropDownStyle = "DropDownList"; $cReasoningFormat.BackColor = [Drawing.Color]::FromArgb(50, 50, 50); $cReasoningFormat.ForeColor = "White"; $cReasoningFormat.FlatStyle = "Flat"
@("auto (binario=auto)", "deepseek", "deepseek-legacy", "none") | ForEach-Object { $cReasoningFormat.Items.Add($_) | Out-Null }
$cReasoningFormat.SelectedIndex = 0; $pnlInner.Controls.Add($cReasoningFormat)

$lblReasBudget = New-Object Windows.Forms.Label; $lblReasBudget.Text = "Budget:"; $lblReasBudget.Location = New-Object Drawing.Point(685, 643); $lblReasBudget.AutoSize = $true; $lblReasBudget.ForeColor = "White"; $pnlInner.Controls.Add($lblReasBudget)
$txtReasoningBudget = New-Object Windows.Forms.TextBox; $txtReasoningBudget.Text = "512"; $txtReasoningBudget.Location = New-Object Drawing.Point(745, 640); $txtReasoningBudget.Width = 70; $txtReasoningBudget.BackColor = [Drawing.Color]::FromArgb(50, 50, 50); $txtReasoningBudget.ForeColor = [Drawing.Color]::LimeGreen; $pnlInner.Controls.Add($txtReasoningBudget)

$lblPresetInfo = New-Object Windows.Forms.Label
$lblPresetInfo.Text = "Modo: Configuracion generica"
$lblPresetInfo.Location = New-Object Drawing.Point(15, 678)
$lblPresetInfo.Size = New-Object Drawing.Size(860, 36)
$lblPresetInfo.ForeColor = [Drawing.Color]::LightGray
$lblPresetInfo.Font = New-Object Drawing.Font("Segoe UI", 8, [Drawing.FontStyle]::Bold)
$pnlInner.Controls.Add($lblPresetInfo)

function Set-UiComboZeroItem($cb, $text) {
    if (-not $cb -or $cb.Items.Count -eq 0) { return }
    $idx = $cb.SelectedIndex
    $cb.Items[0] = $text
    $cb.SelectedIndex = $idx
}

function Set-UiLanguage($lang) {
    $script:UI_LANG = $lang
    $en = ($lang -eq "en")
    $lblPath.Text = if ($en) { "Models Folder:" } else { "Carpeta Modelos:" }
    $lblHermes.Text = "Hermes Config:"
    $lblS.Text = if ($en) { "Search:" } else { "Buscador:" }
    $btnBrowse.Text = if ($en) { "BROWSE" } else { "FOLDER" }
    $dgv.Columns[0].HeaderText = if ($en) { "Model" } else { "Modelo" }
    $dgv.Columns[2].HeaderText = if ($en) { "Origin" } else { "Origen" }
    $pnl.Text = if ($en) { "  Blackwell RTX 5080 Inference Optimization  " } else { "  Optimizacion de Inferencia Blackwell RTX 5080  " }
    $lblKvD.Text = "KV Draft (MTP):"
    $lblKvDTip.Text = if ($en) { "MTP draft KV cache. 'No flag' = binary default (f16). q4_0: -75% VRAM." } else { "KV del contexto draft MTP. 'Sin flag' = f16 del binario. q4_0: -75% VRAM." }
    $chkMmproj.Text = if ($en) { "Vision Analyzer (MMProj)" } else { "Analizador de Imagen (MMProj / Visión)" }
    $chkLan.Text = if ($en) { "EXPOSE SERVER ON LOCAL NETWORK (LAN)" } else { "EXPONER SERVIDOR EN RED LOCAL (LAN)" }
    $lblSampling.Text = if ($en) { "SAMPLING (tested Qwen defaults; adjust per model if needed)" } else { "SAMPLING (defaults = config ultra testeada Qwen; ajustar por modelo si hace falta)" }
    $lblMotor.Text = if ($en) { "ENGINE / MoE / ENGRAM (empty or 'No flag' = no flag passed, uses binary default)" } else { "MOTOR / MoE / ENGRAM (vacio o 'Sin flag' = no se pasa flag, usa default del binario)" }
    $lblMoeCacheTip.Text = if ($en) { "(empty=no flag; 0 / auto)" } else { "(vacio=sin flag; 0 / auto)" }
    if ($btn) { $btn.Text = if ($en) { "LAUNCH BLACKWELL LAB" } else { "LANZAR LABORATORIO BLACKWELL" } }
    if ($btnUpdate) {
        if ($script:UPDATE_AHEAD -gt 0) {
            $btnUpdate.Text = if ($en) { "UPDATE (+$($script:UPDATE_AHEAD))" } else { "ACTUALIZAR (+$($script:UPDATE_AHEAD))" }
        } else {
            $btnUpdate.Text = if ($en) { "CHECK / UPDATE" } else { "ACTUALIZAR llama.cpp" }
        }
    }
    Set-UiComboZeroItem $cBat $(if ($en) { "No flag (binary=512)" } else { "Sin flag (binario=512)" })
    Set-UiComboZeroItem $cKvD $(if ($en) { "No flag (binary=f16)" } else { "Sin flag (binario=f16)" })
    Set-UiComboZeroItem $cMtpMax $(if ($en) { "2 (binary=2)" } else { "2 (binario=2)" })
    Set-UiComboZeroItem $cMtpPMin $(if ($en) { "0.00 (binary=0.00)" } else { "0.00 (binario=0.00)" })
    Set-UiComboZeroItem $cThreads $(if ($en) { "No flag (binary=auto)" } else { "Sin flag (binario=auto)" })
    Set-UiComboZeroItem $cLoadMode $(if ($en) { "No flag (binary=auto)" } else { "Sin flag (binario=auto)" })
    Set-UiComboZeroItem $cLazyMode $(if ($en) { "No flag (binary=off)" } else { "Sin flag (binario=off)" })
    Set-UiComboZeroItem $cReasoning $(if ($en) { "auto (No flag, binary=auto)" } else { "auto (Sin flag, binario=auto)" })
    Set-UiComboZeroItem $cReasoningFormat $(if ($en) { "auto (binary=auto)" } else { "auto (binario=auto)" })
}

$cLang.Add_SelectedIndexChanged({
    $newLang = if ($cLang.SelectedIndex -eq 1) { "en" } else { "es" }
    Set-UiLanguage $newLang
    try {
        $conf = @{ ModelRoot = $txtPath.Text; HermesConfig = $txtHermes.Text; ExposeLan = $chkLan.Checked; Language = $newLang }
        $conf | ConvertTo-Json | Out-File $CONFIG_PATH -Force
    } catch {}
})

# Re-sincronizar fila 0 ahora que todos los controles existen
if ($dgv.SelectedRows.Count -gt 0 -and $dgv.SelectedRows[0].Cells[6].Value) {
    Load-ModelProfile $dgv.SelectedRows[0].Cells[6].Value
}

# ── Helpers Configuraciones Guardables por Modelo (dedup) + Set desde Benchmark ──
$PRESETS_FILE = Join-Path $PSScriptRoot "model_presets.json"
function Load-AllModelPresets {
    if (Test-Path $PRESETS_FILE) {
        try {
            $raw = Get-Content $PRESETS_FILE -Raw | ConvertFrom-Json
            $ht = @{}
            foreach ($p in $raw.PSObject.Properties) { $ht[$p.Name] = @($p.Value) }
            return $ht
        } catch {}
    }
    return @{}
}
function Save-AllModelPresets($ht) {
    $ht | ConvertTo-Json -Depth 10 | Out-File $PRESETS_FILE -Force -Encoding utf8
}
function Get-CurrentConfigObject($modelPath) {
    $inv = [System.Globalization.CultureInfo]::InvariantCulture
    $ctx = $cCtx.SelectedItem.Split(" ")[0]; $ngl = $cGpu.SelectedItem.Split(" ")[0]; $np = $cPar.SelectedItem.Split(" ")[0]
    $ub = if ($cBat.SelectedIndex -eq 0) { "Default" } else { [string]$cBat.SelectedItem }
    $kvRaw = $cKv.SelectedItem.Split(" ")[0]
    $kvDRaw = if ($cKvD.SelectedIndex -eq 0) { "default" } else { $cKvD.SelectedItem }
    $mtpVal = if ($chkMtp.Checked) { "1" } else { "0" }
    $dsparkVal = if ($chkDspark.Checked -and $chkDspark.Enabled) { "1" } else { "0" }
    $draftPath = if ($dsparkVal -eq "1") { Get-DsparkPath $modelPath } else { if ($chkDflash.Checked) { Get-DflashPath $modelPath } else { "" } }
    $dflashVal = if ($dsparkVal -eq "1" -or $chkDflash.Checked) { "1" } else { "0" }
    $mmprojVal = if ($chkMmproj.Checked -and $chkMmproj.Enabled) { "1" } else { "0" }
    $mmprojPath = if ($mmprojVal -eq "1") { Get-MmprojPath $modelPath } else { "" }
    return [ordered]@{
        modelPath         = $modelPath
        ctx               = $ctx
        ngl               = $ngl
        np                = $np
        ub                = $ub
        kv                = $kvRaw
        kvD               = $kvDRaw
        mtp               = $mtpVal
        draftMax          = $cMtpMax.SelectedItem.Split(" ")[0]
        draftPMin         = $cMtpPMin.SelectedItem.Split(" ")[0]
        dflash            = $dflashVal
        dspark            = $dsparkVal
        draftPath         = $draftPath
        mmproj            = $mmprojVal
        mmprojPath        = $mmprojPath
        temp              = (($sTemp.Track.Value * $sTemp.Step).ToString($sTemp.Format, $inv)).Replace(',', '.')
        topP              = (($sTopP.Track.Value * $sTopP.Step).ToString($sTopP.Format, $inv)).Replace(',', '.')
        topK              = (($sTopK.Track.Value * $sTopK.Step).ToString($sTopK.Format, $inv)).Replace(',', '.')
        minP              = (($sMinP.Track.Value * $sMinP.Step).ToString($sMinP.Format, $inv)).Replace(',', '.')
        presenceP         = (($sPresence.Track.Value * $sPresence.Step).ToString($sPresence.Format, $inv)).Replace(',', '.')
        repeatP           = (($sRepeat.Track.Value * $sRepeat.Step).ToString($sRepeat.Format, $inv)).Replace(',', '.')
        threads           = if ($cThreads.SelectedIndex -gt 0) { [string]$cThreads.SelectedItem } else { "" }
        nCpuMoe           = if ($chkCpuMoe.Checked -and $txtCpuMoe.Text.Trim() -ne "") { $txtCpuMoe.Text.Trim() } else { "" }
        loadMode          = if ($cLoadMode.SelectedIndex -gt 0) { [string]$cLoadMode.SelectedItem } else { "" }
        lazyMode          = if ($cLazyMode.SelectedIndex -gt 0) { [string]$cLazyMode.SelectedItem } else { "" }
        overrideTensor    = $txtOverrideTensor.Text.Trim()
        moeCacheMib       = $txtMoeCache.Text.Trim()
        reasoning         = if ($cReasoning.SelectedIndex -eq 0) { "auto" } else { [string]$cReasoning.SelectedItem }
        reasoningPreserve = if ($chkReasoningPreserve.Checked) { "1" } else { "0" }
        reasoningFormat   = if ($cReasoningFormat.SelectedIndex -eq 0) { "auto" } else { [string]$cReasoningFormat.SelectedItem }
        reasoningBudget   = if ($txtReasoningBudget.Text.Trim() -ne "") { $txtReasoningBudget.Text.Trim() } else { "512" }
    }
}
function Get-ConfigFingerprintMain($c) {
    $keys = @("ctx","ngl","np","ub","kv","kvD","mtp","draftMax","draftPMin","dflash","dspark","mmproj","temp","topP","topK","minP","presenceP","repeatP","threads","nCpuMoe","loadMode","lazyMode","overrideTensor","moeCacheMib","reasoning","reasoningPreserve","reasoningFormat","reasoningBudget")
    return (($keys | ForEach-Object { "$_=$($c.$_)" }) -join "|")
}
function Get-ConfigFlagSummary($c) {
    $ctxK = switch ("$($c.ctx)") { "32768"{"32K"} "65536"{"64K"} "131072"{"128K"} "163840"{"160K"} "196608"{"192K"} "262144"{"256K"} default{"$($c.ctx)"} }
    $mtpS = if ($c.mtp -eq "1") { "MTP:ON(n=$($c.draftMax))" } else { "MTP:OFF" }
    $moeS = if ($c.nCpuMoe) { "MoE:$($c.nCpuMoe)" } else { "MoE:OFF" }
    return "$ctxK | ngl=$($c.ngl) | ub=$($c.ub) | $mtpS | $moeS | kv=$($c.kv) | t=$($c.temp) | reas=$($c.reasoningBudget)"
}
function Apply-ConfigObject($c) {
    if (-not $c) { return }
    for ($i = 0; $i -lt $cCtx.Items.Count; $i++) { if ($cCtx.Items[$i].ToString().StartsWith("$($c.ctx)")) { $cCtx.SelectedIndex = $i; break } }
    for ($i = 0; $i -lt $cGpu.Items.Count; $i++) { if ($cGpu.Items[$i].ToString().StartsWith("$($c.ngl)")) { $cGpu.SelectedIndex = $i; break } }
    for ($i = 0; $i -lt $cPar.Items.Count; $i++) { if ($cPar.Items[$i].ToString().StartsWith("$($c.np)")) { $cPar.SelectedIndex = $i; break } }
    if ($c.ub -eq "Default") { $cBat.SelectedIndex = 0 } else { $cBat.SelectedItem = "$($c.ub)" }
    for ($i = 0; $i -lt $cKv.Items.Count; $i++) { if ($cKv.Items[$i].ToString().StartsWith("$($c.kv)")) { $cKv.SelectedIndex = $i; break } }
    if ($c.kvD -eq "default" -or -not $c.kvD) { $cKvD.SelectedIndex = 0 } else { $cKvD.SelectedItem = "$($c.kvD)" }
    $chkMtp.Checked = ($c.mtp -eq "1")
    for ($i = 0; $i -lt $cMtpMax.Items.Count; $i++) { if ($cMtpMax.Items[$i].ToString().StartsWith("$($c.draftMax)")) { $cMtpMax.SelectedIndex = $i; break } }
    for ($i = 0; $i -lt $cMtpPMin.Items.Count; $i++) { if ($cMtpPMin.Items[$i].ToString().StartsWith("$($c.draftPMin)")) { $cMtpPMin.SelectedIndex = $i; break } }
    $chkDflash.Checked = ($c.dflash -eq "1")
    $chkDspark.Checked = ($c.dspark -eq "1" -and $chkDspark.Enabled)
    $chkMmproj.Checked = ($c.mmproj -eq "1" -and $chkMmproj.Enabled)
    $inv = [System.Globalization.CultureInfo]::InvariantCulture
    if ($c.temp) { $v = [double]$c.temp; $sTemp.Track.Value = [int]($v / $sTemp.Step); $sTemp.Lbl.Text = $v.ToString($sTemp.Format, $inv) }
    if ($c.topP) { $v = [double]$c.topP; $sTopP.Track.Value = [int]($v / $sTopP.Step); $sTopP.Lbl.Text = $v.ToString($sTopP.Format, $inv) }
    if ($c.topK) { $v = [double]$c.topK; $sTopK.Track.Value = [int]($v / $sTopK.Step); $sTopK.Lbl.Text = $v.ToString($sTopK.Format, $inv) }
    if ($c.minP) { $v = [double]$c.minP; $sMinP.Track.Value = [int]($v / $sMinP.Step); $sMinP.Lbl.Text = $v.ToString($sMinP.Format, $inv) }
    if ($c.presenceP) { $v = [double]$c.presenceP; $sPresence.Track.Value = [int]($v / $sPresence.Step); $sPresence.Lbl.Text = $v.ToString($sPresence.Format, $inv) }
    if ($c.repeatP) { $v = [double]$c.repeatP; $sRepeat.Track.Value = [int]($v / $sRepeat.Step); $sRepeat.Lbl.Text = $v.ToString($sRepeat.Format, $inv) }
    if ($c.threads) { $cThreads.SelectedItem = "$($c.threads)" } else { $cThreads.SelectedIndex = 0 }
    if ($c.nCpuMoe) { $chkCpuMoe.Checked = $true; $txtCpuMoe.Text = "$($c.nCpuMoe)" } else { $chkCpuMoe.Checked = $false }
    if ($c.loadMode) { $cLoadMode.SelectedItem = "$($c.loadMode)" } else { $cLoadMode.SelectedIndex = 0 }
    if ($c.lazyMode) { $cLazyMode.SelectedItem = "$($c.lazyMode)" } else { $cLazyMode.SelectedIndex = 0 }
    $txtOverrideTensor.Text = "$($c.overrideTensor)"
    $txtMoeCache.Text = "$($c.moeCacheMib)"
    if ($c.reasoning -and $c.reasoning -ne "auto") { $cReasoning.SelectedItem = "$($c.reasoning)" } else { $cReasoning.SelectedIndex = 0 }
    $chkReasoningPreserve.Checked = ($c.reasoningPreserve -ne "0")
    if ($c.reasoningFormat -and $c.reasoningFormat -ne "auto") { $cReasoningFormat.SelectedItem = "$($c.reasoningFormat)" } else { $cReasoningFormat.SelectedIndex = 0 }
    if ($c.reasoningBudget) { $txtReasoningBudget.Text = "$($c.reasoningBudget)" }
}
$script:CURRENT_MODEL_PRESETS = @()
$script:SUPPRESS_PRESET_APPLY = $false
function Refresh-SavedPresets($mPath) {
    $script:SUPPRESS_PRESET_APPLY = $true
    try {
        $cSavedPresets.Items.Clear()
        $script:CURRENT_MODEL_PRESETS = @()
        if (-not $mPath) { return }

        $merged = New-Object System.Collections.Generic.List[object]
        $seenFp = @{}

        # 1. Configs desde benchmarks_data.json (mismo listado que el dashboard de benchmarks)
        if (Test-Path $BENCH_DATA_PATH) {
            try {
                $bRaw = Get-Content $BENCH_DATA_PATH -Raw | ConvertFrom-Json
                if ($bRaw -and ($bRaw.PSObject.Properties.Name -contains $mPath)) {
                    $bRows = @($bRaw.$mPath | Sort-Object {
                        $ctxN = [double]$_.config.ctx
                        $tgN = [double]$_.tgMean
                        $ppN = [double]$_.ppMean
                        ($ctxN / 1000.0) + ($tgN * 20.0) + ($ppN * 0.5)
                    } -Descending)
                    foreach ($br in $bRows) {
                        if (-not $br.config) { continue }
                        $fp = Get-ConfigFingerprintMain $br.config
                        if (-not $seenFp.ContainsKey($fp)) {
                            $seenFp[$fp] = $true
                            $badge = "[Bench $($br.id) | PP $($br.ppMean) / TG $($br.tgMean)] "
                            $merged.Add([pscustomobject]@{ cfg = $br.config; badge = $badge; fp = $fp })
                        }
                    }
                }
            } catch {}
        }

        # 2. Configs guardadas manualmente en model_presets.json
        $all = Load-AllModelPresets
        if ($all.ContainsKey($mPath)) {
            foreach ($p in @($all[$mPath])) {
                $fp = Get-ConfigFingerprintMain $p
                if (-not $seenFp.ContainsKey($fp)) {
                    $seenFp[$fp] = $true
                    $merged.Add([pscustomobject]@{ cfg = $p; badge = ""; fp = $fp })
                }
            }
        }

        $activeFp = ""
        try { $activeFp = Get-ConfigFingerprintMain (Get-CurrentConfigObject $mPath) } catch {}
        $activeIdx = -1
        $i = 0
        $presetList = New-Object System.Collections.Generic.List[object]
        foreach ($item in $merged) {
            $presetList.Add($item.cfg)
            $isAct = ($activeFp -and ($item.fp -eq $activeFp))
            $prefix = if ($isAct) { "★ ACTIVO | " } else { "" }
            $label = "$prefix$($item.badge)$(Get-ConfigFlagSummary $item.cfg)"
            $cSavedPresets.Items.Add($label) | Out-Null
            if ($isAct -and $activeIdx -lt 0) { $activeIdx = $i }
            $i++
        }
        $script:CURRENT_MODEL_PRESETS = $presetList.ToArray()
        if ($activeIdx -ge 0 -and $activeIdx -lt $cSavedPresets.Items.Count) {
            $cSavedPresets.SelectedIndex = $activeIdx
        }
    } finally {
        $script:SUPPRESS_PRESET_APPLY = $false
    }
}
function Save-ModelPresetIfUnique($mPath, $cfgObj) {
    if (-not $mPath -or -not $cfgObj) { return $false }
    $all = Load-AllModelPresets
    if (-not $all.ContainsKey($mPath)) { $all[$mPath] = @() }
    $fp = Get-ConfigFingerprintMain $cfgObj
    foreach ($existing in $all[$mPath]) {
        if ((Get-ConfigFingerprintMain $existing) -eq $fp) { return $false }
    }
    $all[$mPath] = @($all[$mPath]) + @($cfgObj)
    Save-AllModelPresets $all
    Refresh-SavedPresets $mPath
    return $true
}

$cSavedPresets.Add_SelectedIndexChanged({
    if ($script:SUPPRESS_PRESET_APPLY) { return }
    $idx = $cSavedPresets.SelectedIndex
    if ($idx -ge 0 -and $idx -lt $script:CURRENT_MODEL_PRESETS.Count) {
        Apply-ConfigObject $script:CURRENT_MODEL_PRESETS[$idx]
        if ($dgv.SelectedRows.Count -gt 0 -and $dgv.SelectedRows[0].Cells[6].Value) {
            Refresh-SavedPresets $dgv.SelectedRows[0].Cells[6].Value
        }
    }
})
$btnSavePreset.Add_Click({
    if ($dgv.SelectedRows.Count -eq 0) { return }
    $mPath = $dgv.SelectedRows[0].Cells[6].Value
    $cfgObj = Get-CurrentConfigObject $mPath
    $added = Save-ModelPresetIfUnique $mPath $cfgObj
    $en = ($script:UI_LANG -eq "en")
    if ($added) {
        $lblPresetInfo.Text = if ($en) { "Config saved for this model." } else { "Configuracion guardada para este modelo." }
        $lblPresetInfo.ForeColor = [Drawing.Color]::LimeGreen
    } else {
        $lblPresetInfo.Text = if ($en) { "Duplicate config skipped (already saved)." } else { "Configuracion ya existente (no se duplico)." }
        $lblPresetInfo.ForeColor = [Drawing.Color]::Gold
    }
})
if ($dgv.SelectedRows.Count -gt 0 -and $dgv.SelectedRows[0].Cells[6].Value) {
    Refresh-SavedPresets $dgv.SelectedRows[0].Cells[6].Value
}

# ── Botón Lanzar (Maximum Impact) + Versión + Actualizar ──
$script:UPDATE_AHEAD = 0
$script:UPSTREAM_HASH = ""
$script:UPSTREAM_DATE = ""
$script:UPSTREAM_NOTES = ""
$script:LOCAL_VER_TEXT = ""
$script:PREBUILT_TAG = ""
$script:PREBUILT_DATE = ""
$script:PREBUILT_ZIP_URL = ""
$script:PREBUILT_CUDART_URL = ""
$script:PREBUILT_ZIP_NAME = ""
$script:PREBUILT_NOTES = ""

$lblVersion = New-Object Windows.Forms.Label
$lblVersion.Text = if ($script:UI_LANG -eq "en") { "Checking llama.cpp version..." } else { "Verificando version de llama.cpp..." }
$lblVersion.Location = New-Object Drawing.Point(20, 850); $lblVersion.Size = New-Object Drawing.Size(185, 60); $lblVersion.Anchor = "Bottom,Left"
$lblVersion.ForeColor = [Drawing.Color]::Silver; $lblVersion.Font = New-Object Drawing.Font("Segoe UI", 8)
$form.Controls.Add($lblVersion)

$btnBench = New-Object Windows.Forms.Button
$btnBench.Text = "Benchmarking"
$btnBench.Location = New-Object Drawing.Point(210, 850); $btnBench.Size = New-Object Drawing.Size(135, 60); $btnBench.Anchor = "Bottom,Left"
$btnBench.BackColor = [Drawing.Color]::FromArgb(70, 55, 25); $btnBench.ForeColor = [Drawing.Color]::Gold; $btnBench.FlatStyle = "Flat"
$btnBench.Font = New-Object Drawing.Font("Segoe UI", 10, [Drawing.FontStyle]::Bold); $btnBench.Cursor = [Windows.Forms.Cursors]::Hand
$form.Controls.Add($btnBench)

$btn = New-Object Windows.Forms.Button
$btn.Text = "LANZAR LABORATORIO BLACKWELL"
$btn.Location = New-Object Drawing.Point(355, 850); $btn.Size = New-Object Drawing.Size(370, 60); $btn.Anchor = "Bottom"
$btn.BackColor = [Drawing.Color]::LimeGreen; $btn.ForeColor = [Drawing.Color]::Black; $btn.FlatStyle = "Flat"
$btn.Font = New-Object Drawing.Font("Segoe UI", 14, [Drawing.FontStyle]::Bold); $btn.Cursor = [Windows.Forms.Cursors]::Hand

$btnUpdate = New-Object Windows.Forms.Button
$btnUpdate.Text = "ACTUALIZAR llama.cpp"
$btnUpdate.Location = New-Object Drawing.Point(735, 850); $btnUpdate.Size = New-Object Drawing.Size(205, 60); $btnUpdate.Anchor = "Bottom,Right"
$btnUpdate.BackColor = [Drawing.Color]::FromArgb(45, 55, 70); $btnUpdate.ForeColor = [Drawing.Color]::Cyan; $btnUpdate.FlatStyle = "Flat"
$btnUpdate.Font = New-Object Drawing.Font("Segoe UI", 10, [Drawing.FontStyle]::Bold); $btnUpdate.Cursor = [Windows.Forms.Cursors]::Hand
$form.Controls.Add($btnUpdate)

$btnBench.Add_Click({
    if ($dgv.SelectedRows.Count -eq 0) { return }
    $mPath = $dgv.SelectedRows[0].Cells[6].Value
    $cfgObj = Get-CurrentConfigObject $mPath
    $tmpCfg = Join-Path $PSScriptRoot "_bench_active_cfg.json"
    $outSet = Join-Path $PSScriptRoot "_bench_set_cfg.json"
    Remove-Item $outSet -Force -ErrorAction SilentlyContinue
    $cfgObj | ConvertTo-Json -Depth 6 | Out-File $tmpCfg -Encoding utf8 -Force
    $benchScript = Join-Path $PSScriptRoot "benchmark_dashboard.ps1"
    & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $benchScript -ModelPath $mPath -ConfigJson $tmpCfg -Lang $script:UI_LANG -OutSetFile $outSet
    Remove-Item $tmpCfg -Force -ErrorAction SilentlyContinue
    if (Test-Path $outSet) {
        try {
            $setCfg = Get-Content $outSet -Raw | ConvertFrom-Json
            if ($setCfg._action -eq "RESET_DEFAULT") {
                if ($script:MODEL_PROFILES.ContainsKey($mPath)) {
                    $script:MODEL_PROFILES.Remove($mPath)
                    $script:MODEL_PROFILES | ConvertTo-Json -Depth 5 | Out-File $PROFILE_FILE -Force -Encoding utf8
                }
                Load-ModelProfile $mPath
                Refresh-SavedPresets $mPath
                $lblPresetInfo.Text = if ($script:UI_LANG -eq "en") { "Settings reset to model default." } else { "Configuracion restaurada al default del modelo." }
                $lblPresetInfo.ForeColor = [Drawing.Color]::Cyan
            } else {
                Apply-ConfigObject $setCfg
                Save-ModelPresetIfUnique $mPath $setCfg | Out-Null
                Refresh-SavedPresets $mPath
            }
        } catch {}
        Remove-Item $outSet -Force -ErrorAction SilentlyContinue
    }
    Update-Grid
})

function Start-VersionCheckAsync {
    $repoDir = Split-Path $PSScriptRoot -Parent
    $customDir = $PSScriptRoot
    $script:verPs = [PowerShell]::Create()
    $null = $script:verPs.AddScript({
        param($dir, $cDir)
        Set-Location $dir
        $localCommit = (& git rev-parse --short HEAD 2>$null)
        $localDate = (& git log -1 --format="%ad" --date=short 2>$null)
        $exePath = Join-Path $dir "build\bin\Release\llama-server.exe"
        if (-not (Test-Path $exePath)) { $exePath = Join-Path $dir "llama-server.exe" }
        if (-not (Test-Path $exePath)) { $exePath = Join-Path $cDir "llama-server.exe" }
        $binBuild = ""
        if (Test-Path $exePath) {
            $verLine = (& $exePath --version 2>&1 | Select-String -Pattern "build\s+\d+" | Select-Object -First 1)
            if ($verLine -and $verLine.Line -match "build\s+(\d+)") { $binBuild = "b$($Matches[1])" }
        }
        $fetchOk = $false
        & git fetch upstream --quiet 2>$null
        if ($LASTEXITCODE -eq 0) { $fetchOk = $true }
        $ahead = 0
        $upHash = ""
        $upDate = ""
        $notes = ""
        if ($fetchOk) {
            $aheadRaw = (& git rev-list --count HEAD..upstream/master 2>$null)
            if ($aheadRaw -match "^\d+$") { $ahead = [int]$aheadRaw }
            $upHash = (& git rev-parse --short upstream/master 2>$null)
            $upDate = (& git log -1 --format="%ad" --date=short upstream/master 2>$null)
            if ($ahead -gt 0) {
                $notes = ((& git log -n 15 --format="* %h (%ad) %s" --date=short HEAD..upstream/master 2>$null) -join "`r`n")
            }
        }
        $preTag = ""; $preDate = ""; $preZip = ""; $preCudart = ""; $preName = ""; $preNotes = ""
        try {
            [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
            $rels = Invoke-RestMethod -Uri "https://api.github.com/repos/ggml-org/llama.cpp/releases?per_page=8" -Headers @{"User-Agent"="llama-cpp-custom"} -TimeoutSec 8
            foreach ($r in $rels) {
                $zipAsset = $r.assets | Where-Object { $_.name -match "^llama-.*-bin-win-cuda-13\..*-x64\.zip$" } | Select-Object -First 1
                if (-not $zipAsset) {
                    $zipAsset = $r.assets | Where-Object { $_.name -match "^llama-.*-bin-win-cuda-12\..*-x64\.zip$" } | Select-Object -First 1
                }
                if ($zipAsset) {
                    $preTag = [string]$r.tag_name
                    $preDate = ([string]$r.published_at).Substring(0, 10)
                    $preZip = [string]$zipAsset.browser_download_url
                    $preName = [string]$zipAsset.name
                    if ($preName -match "cuda-(\d+\.\d+)-x64") {
                        $cudaVer = $Matches[1]
                        $cudartAsset = $r.assets | Where-Object { $_.name -eq "cudart-llama-bin-win-cuda-$cudaVer-x64.zip" } | Select-Object -First 1
                        if ($cudartAsset) { $preCudart = [string]$cudartAsset.browser_download_url }
                    }
                    $preNotes = ([string]$r.body -replace "`r?`n", "`r`n")
                    if ($preNotes.Length -gt 800) { $preNotes = $preNotes.Substring(0, 800) + "..." }
                    break
                }
            }
        } catch {}
        return @{
            LocalCommit = $localCommit
            LocalDate   = $localDate
            BinBuild    = $binBuild
            FetchOk     = $fetchOk
            Ahead       = $ahead
            UpHash      = $upHash
            UpDate      = $upDate
            Notes       = $notes
            PreTag      = $preTag
            PreDate     = $preDate
            PreZip      = $preZip
            PreCudart   = $preCudart
            PreName     = $preName
            PreNotes    = $preNotes
        }
    }).AddArgument($repoDir).AddArgument($customDir)

    $script:verHandle = $script:verPs.BeginInvoke()
    $script:verTimer = New-Object Windows.Forms.Timer
    $script:verTimer.Interval = 350
    $script:verTimer.Add_Tick({
        if ($script:verHandle -and $script:verHandle.IsCompleted) {
            $script:verTimer.Stop(); $script:verTimer.Dispose()
            try {
                $res = $script:verPs.EndInvoke($script:verHandle) | Select-Object -Last 1
                if ($res) {
                    $en = ($script:UI_LANG -eq "en")
                    $bTxt = if ($res.BinBuild) { "$($res.BinBuild) " } else { "" }
                    $script:LOCAL_VER_TEXT = "$bTxt($($res.LocalCommit) | $($res.LocalDate))"
                    $script:UPDATE_AHEAD = [int]$res.Ahead
                    $script:UPSTREAM_HASH = [string]$res.UpHash
                    $script:UPSTREAM_DATE = [string]$res.UpDate
                    $script:UPSTREAM_NOTES = [string]$res.Notes
                    $script:PREBUILT_TAG = [string]$res.PreTag
                    $script:PREBUILT_DATE = [string]$res.PreDate
                    $script:PREBUILT_ZIP_URL = [string]$res.PreZip
                    $script:PREBUILT_CUDART_URL = [string]$res.PreCudart
                    $script:PREBUILT_ZIP_NAME = [string]$res.PreName
                    $script:PREBUILT_NOTES = [string]$res.PreNotes
                    if (-not $res.FetchOk) {
                        $lblVersion.Text = if ($en) { "Local: $($script:LOCAL_VER_TEXT)`nUpstream: offline / check failed" } else { "Actual: $($script:LOCAL_VER_TEXT)`nUpstream: sin conexion" }
                        $lblVersion.ForeColor = [Drawing.Color]::Gray
                    }
                    elseif ($res.Ahead -gt 0) {
                        $lblVersion.Text = if ($en) { "Local: $($script:LOCAL_VER_TEXT)`nNew: $($res.UpHash) ($($res.UpDate)) | +$($res.Ahead)" } else { "Actual: $($script:LOCAL_VER_TEXT)`nNueva: $($res.UpHash) ($($res.UpDate)) | +$($res.Ahead)" }
                        $lblVersion.ForeColor = [Drawing.Color]::Gold
                        $btnUpdate.BackColor = [Drawing.Color]::FromArgb(200, 130, 0)
                        $btnUpdate.ForeColor = [Drawing.Color]::Black
                        $btnUpdate.Text = if ($en) { "UPDATE (+$($res.Ahead))" } else { "ACTUALIZAR (+$($res.Ahead))" }
                    }
                    else {
                        $lblVersion.Text = if ($en) { "Local: $($script:LOCAL_VER_TEXT)`nUp to date ($($res.UpHash) | $($res.UpDate))" } else { "Actual: $($script:LOCAL_VER_TEXT)`nAl dia ($($res.UpHash) | $($res.UpDate))" }
                        $lblVersion.ForeColor = [Drawing.Color]::LimeGreen
                        $btnUpdate.Text = if ($en) { "CHECK / UPDATE" } else { "ACTUALIZAR llama.cpp" }
                    }
                }
            } catch {}
            finally { if ($script:verPs) { $script:verPs.Dispose() } }
        }
    })
    $script:verTimer.Start()
}

function Show-UpdateProgressDialog {
    param(
        [string]$Mode = "source",
        [string]$PrebuiltZipUrl = "",
        [string]$PrebuiltCudartUrl = "",
        [bool]$SkipBuild = $false
    )
    $script:updEn = ($script:UI_LANG -eq "en")
    $script:updForm = New-Object Windows.Forms.Form
    $script:updForm.Text = if ($script:updEn) { "Updating llama.cpp Custom (RTX 5080)" } else { "Actualizando llama.cpp Custom (RTX 5080)" }
    $script:updForm.ClientSize = New-Object Drawing.Size(680, 420)
    $script:updForm.StartPosition = "CenterParent"
    $script:updForm.BackColor = [Drawing.Color]::FromArgb(25, 25, 25)
    $script:updForm.ForeColor = [Drawing.Color]::White
    $script:updForm.FormBorderStyle = "FixedDialog"
    $script:updForm.MaximizeBox = $false; $script:updForm.MinimizeBox = $false

    $script:updLblStep = New-Object Windows.Forms.Label
    $script:updLblStep.Text = if ($script:updEn) { "Starting update..." } else { "Iniciando actualizacion..." }
    $script:updLblStep.Location = New-Object Drawing.Point(20, 18); $script:updLblStep.Size = New-Object Drawing.Size(640, 24)
    $script:updLblStep.ForeColor = [Drawing.Color]::Cyan; $script:updLblStep.Font = New-Object Drawing.Font("Segoe UI", 10, [Drawing.FontStyle]::Bold)
    $script:updForm.Controls.Add($script:updLblStep)

    $script:updPb = New-Object Windows.Forms.ProgressBar
    $script:updPb.Location = New-Object Drawing.Point(20, 48); $script:updPb.Size = New-Object Drawing.Size(640, 24)
    $script:updPb.Minimum = 0; $script:updPb.Maximum = 100; $script:updPb.Value = 5; $script:updPb.Style = "Continuous"
    $script:updForm.Controls.Add($script:updPb)

    $script:updTxtLog = New-Object Windows.Forms.TextBox
    $script:updTxtLog.Multiline = $true; $script:updTxtLog.ReadOnly = $true; $script:updTxtLog.ScrollBars = "Vertical"
    $script:updTxtLog.Location = New-Object Drawing.Point(20, 84); $script:updTxtLog.Size = New-Object Drawing.Size(640, 275)
    $script:updTxtLog.BackColor = [Drawing.Color]::FromArgb(15, 15, 15); $script:updTxtLog.ForeColor = [Drawing.Color]::LightGray
    $script:updTxtLog.Font = New-Object Drawing.Font("Consolas", 9)
    $script:updForm.Controls.Add($script:updTxtLog)

    $script:updBtnClose = New-Object Windows.Forms.Button
    $script:updBtnClose.Text = if ($script:updEn) { "Close" } else { "Cerrar" }
    $script:updBtnClose.Enabled = $false
    $script:updBtnClose.Location = New-Object Drawing.Point(540, 372); $script:updBtnClose.Size = New-Object Drawing.Size(120, 32)
    $script:updBtnClose.BackColor = [Drawing.Color]::FromArgb(70, 70, 70); $script:updBtnClose.ForeColor = [Drawing.Color]::White
    $script:updBtnClose.Add_Click({ $script:updForm.Close() })
    $script:updForm.Controls.Add($script:updBtnClose)

    $workerPath = Join-Path $PSScriptRoot "update_llamacpp_worker.ps1"
    $script:updLogFile = Join-Path $PSScriptRoot "_update_progress.log"
    if (Test-Path $script:updLogFile) { Remove-Item $script:updLogFile -Force -ErrorAction SilentlyContinue }
    $script:updLogPos = 0
    $skipArg = if ($SkipBuild) { " -SkipBuild" } else { "" }
    $modeArg = " -Mode $Mode"
    $zipArg = if ($PrebuiltZipUrl) { " -PrebuiltZipUrl `"$PrebuiltZipUrl`"" } else { "" }
    $cudartArg = if ($PrebuiltCudartUrl) { " -PrebuiltCudartUrl `"$PrebuiltCudartUrl`"" } else { "" }

    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = "cmd.exe"
    $psi.Arguments = "/c powershell.exe -NoProfile -ExecutionPolicy Bypass -File `"$workerPath`"$modeArg$zipArg$cudartArg$skipArg > `"$($script:updLogFile)`" 2>&1"
    $psi.UseShellExecute = $false
    $psi.CreateNoWindow = $true
    $psi.WorkingDirectory = $PSScriptRoot

    $script:updProc = New-Object System.Diagnostics.Process
    $script:updProc.StartInfo = $psi

    $script:updTimer = New-Object Windows.Forms.Timer
    $script:updTimer.Interval = 200
    $script:updTimer.Add_Tick({
        if (Test-Path $script:updLogFile) {
            try {
                $fs = [System.IO.File]::Open($script:updLogFile, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read, [System.IO.FileShare]::ReadWrite)
                if ($fs.Length -gt $script:updLogPos) {
                    $fs.Seek($script:updLogPos, [System.IO.SeekOrigin]::Begin) | Out-Null
                    $sr = New-Object System.IO.StreamReader($fs, [System.Text.Encoding]::UTF8)
                    $chunk = $sr.ReadToEnd()
                    $script:updLogPos = $fs.Position
                    $sr.Dispose()
                    foreach ($rawLine in ($chunk -split "`r?`n")) {
                        if ($rawLine -eq "") { continue }
                        if ($rawLine -match "^\[PROGRESS:(\d+)\]") {
                            $val = [Math]::Min(100, [Math]::Max(0, [int]$Matches[1]))
                            $script:updPb.Value = $val
                        }
                        elseif ($rawLine -match "^\[STEP\]\s*(.+)$") {
                            $script:updLblStep.Text = $Matches[1]
                            $script:updTxtLog.AppendText("$rawLine`r`n")
                        }
                        else {
                            $script:updTxtLog.AppendText("$rawLine`r`n")
                        }
                    }
                }
                $fs.Dispose()
            } catch {}
        }
        if ($script:updProc -and $script:updProc.HasExited) {
            $script:updTimer.Stop(); $script:updTimer.Dispose()
            if ($script:updProc.ExitCode -eq 0) {
                $script:updPb.Value = 100
                $script:updLblStep.Text = if ($script:updEn) { "Update complete! Restarting application..." } else { "Actualizacion completada! Reiniciando aplicacion..." }
                $script:updLblStep.ForeColor = [Drawing.Color]::LimeGreen
                $script:updForm.Tag = "RESTART"
                Start-Sleep -Milliseconds 1200
                $script:updForm.Close()
            }
            else {
                $script:updLblStep.Text = if ($script:updEn) { "Update failed (exit $($script:updProc.ExitCode)). Check log." } else { "Error al actualizar (exit $($script:updProc.ExitCode)). Revisa el log." }
                $script:updLblStep.ForeColor = [Drawing.Color]::OrangeRed
                $script:updBtnClose.Enabled = $true
            }
        }
    })

    $script:updForm.Add_Shown({
        $null = $script:updProc.Start()
        $script:updTimer.Start()
    })

    $script:updForm.ShowDialog($form) | Out-Null
    if ($script:updForm.Tag -eq "RESTART") {
        $batPath = Join-Path $PSScriptRoot "Llama-Server_RTX5080.bat"
        if (Test-Path $batPath) {
            Start-Process -FilePath $batPath -WorkingDirectory $PSScriptRoot
        }
        else {
            Start-Process -FilePath "powershell.exe" -ArgumentList "-NoProfile -ExecutionPolicy Bypass -File `"$PSCommandPath`"" -WorkingDirectory $PSScriptRoot
        }
        $form.DialogResult = [Windows.Forms.DialogResult]::Cancel
        $form.Close()
    }
}

function Show-UpdateSelectorDialog {
    $en = ($script:UI_LANG -eq "en")
    $sForm = New-Object Windows.Forms.Form
    $sForm.Text = if ($en) { "Update Center — llama.cpp Custom (RTX 5080)" } else { "Centro de Actualizacion — llama.cpp Custom (RTX 5080)" }
    $sForm.ClientSize = New-Object Drawing.Size(880, 620)
    $sForm.StartPosition = "CenterParent"
    $sForm.BackColor = [Drawing.Color]::FromArgb(24, 24, 28)
    $sForm.ForeColor = [Drawing.Color]::White
    $sForm.FormBorderStyle = "FixedDialog"
    $sForm.MaximizeBox = $false; $sForm.MinimizeBox = $false

    $lblCur = New-Object Windows.Forms.Label
    $lblCur.Location = New-Object Drawing.Point(20, 15); $lblCur.Size = New-Object Drawing.Size(840, 28)
    $lblCur.Font = New-Object Drawing.Font("Segoe UI", 10.5, [Drawing.FontStyle]::Bold)
    $lblCur.ForeColor = [Drawing.Color]::LimeGreen
    $lblCur.Text = if ($en) { "Installed version: $($script:LOCAL_VER_TEXT)" } else { "Version instalada actualmente: $($script:LOCAL_VER_TEXT)" }
    $sForm.Controls.Add($lblCur)

    # Panel Izquierdo: Compilación Manual (Fuente + RTX 5080 sin Ninja)
    $gbSrc = New-Object Windows.Forms.GroupBox
    $gbSrc.Text = if ($en) { "  Option 1: Source + Manual Build (RTX 5080 Native)  " } else { "  Opcion 1: Codigo Fuente + Compilacion Manual (RTX 5080)  " }
    $gbSrc.ForeColor = [Drawing.Color]::Cyan
    $gbSrc.Font = New-Object Drawing.Font("Segoe UI", 9.5, [Drawing.FontStyle]::Bold)
    $gbSrc.Location = New-Object Drawing.Point(20, 52); $gbSrc.Size = New-Object Drawing.Size(410, 300)
    $sForm.Controls.Add($gbSrc)

    $lblSrcInfo = New-Object Windows.Forms.Label
    $lblSrcInfo.Location = New-Object Drawing.Point(15, 28); $lblSrcInfo.Size = New-Object Drawing.Size(380, 210)
    $lblSrcInfo.ForeColor = [Drawing.Color]::WhiteSmoke; $lblSrcInfo.Font = New-Object Drawing.Font("Segoe UI", 9)
    $upVerStr = if ($script:UPSTREAM_HASH) { "$($script:UPSTREAM_HASH) ($($script:UPSTREAM_DATE)) | +$($script:UPDATE_AHEAD) commits" } else { "upstream/master" }
    $lblSrcInfo.Text = if ($en) {
        "Version / Date: $upVerStr`r`n`r`n" +
        "+ Always the LATEST upstream code.`r`n" +
        "+ Built with VS2022 MSBuild (NO Ninja) for RTX 5080 sm_120a.`r`n" +
        "+ Includes CUDA Graphs, FlashAttention-3 & BoringSSL.`r`n" +
        "+ Preserves all custom scripts & cleans build temp files.`r`n`r`n" +
        "- Takes ~10-15 minutes to compile."
    } else {
        "Version / Fecha: $upVerStr`r`n`r`n" +
        "+ Siempre lo ULTIMO del codigo fuente (al dia).`r`n" +
        "+ Compila con VS2022 MSBuild (SIN Ninja) para RTX 5080 sm_120a.`r`n" +
        "+ Incluye CUDA Graphs, FlashAttention-3 y BoringSSL.`r`n" +
        "+ Preserva scripts custom y borra archivos intermedios.`r`n`r`n" +
        "- Demora ~10-15 minutos en compilar."
    }
    $gbSrc.Controls.Add($lblSrcInfo)

    $btnSrc = New-Object Windows.Forms.Button
    $btnSrc.Text = if ($en) { "UPDATE & COMPILE (LATEST)" } else { "ACTUALIZAR Y COMPILAR (LO ULTIMO)" }
    $btnSrc.Location = New-Object Drawing.Point(15, 248); $btnSrc.Size = New-Object Drawing.Size(380, 38)
    $btnSrc.BackColor = [Drawing.Color]::Cyan; $btnSrc.ForeColor = [Drawing.Color]::Black; $btnSrc.FlatStyle = "Flat"
    $btnSrc.Font = New-Object Drawing.Font("Segoe UI", 9.5, [Drawing.FontStyle]::Bold)
    $btnSrc.Add_Click({ $sForm.Tag = "SOURCE"; $sForm.Close() })
    $gbSrc.Controls.Add($btnSrc)

    # Panel Derecho: Precompilado Oficial (GitHub Releases)
    $gbPre = New-Object Windows.Forms.GroupBox
    $gbPre.Text = if ($en) { "  Option 2: Prebuilt Official Release (Fast)  " } else { "  Opcion 2: Build Precompilado Oficial (Rapido)  " }
    $gbPre.ForeColor = [Drawing.Color]::Gold
    $gbPre.Font = New-Object Drawing.Font("Segoe UI", 9.5, [Drawing.FontStyle]::Bold)
    $gbPre.Location = New-Object Drawing.Point(450, 52); $gbPre.Size = New-Object Drawing.Size(410, 300)
    $sForm.Controls.Add($gbPre)

    $lblPreInfo = New-Object Windows.Forms.Label
    $lblPreInfo.Location = New-Object Drawing.Point(15, 28); $lblPreInfo.Size = New-Object Drawing.Size(380, 210)
    $lblPreInfo.ForeColor = [Drawing.Color]::WhiteSmoke; $lblPreInfo.Font = New-Object Drawing.Font("Segoe UI", 9)
    $preVerStr = if ($script:PREBUILT_TAG) { "$($script:PREBUILT_TAG) ($($script:PREBUILT_DATE)) - $($script:PREBUILT_ZIP_NAME)" } else { if ($en) { "Not detected / offline" } else { "No detectado / sin conexion" } }
    $lblPreInfo.Text = if ($en) {
        "Version / Date: $preVerStr`r`n`r`n" +
        "+ Fast (~1 min): downloads official CUDA ZIP, no compiling.`r`n" +
        "+ Deletes old 'build' folder to save disk space.`r`n" +
        "+ Preserves Dashboard, Shim, Tavily MCP & .bat scripts.`r`n`r`n" +
        "- Generic CUDA build (not tuned exclusively for sm_120a).`r`n" +
        "- May trail the very latest source commits."
    } else {
        "Version / Fecha: $preVerStr`r`n`r`n" +
        "+ Rapido (~1 min): descarga ZIP oficial CUDA sin compilar.`r`n" +
        "+ Borra la carpeta 'build' vieja para liberar espacio.`r`n" +
        "+ Preserva Dashboard, Shim, Tavily MCP y scripts .bat.`r`n`r`n" +
        "- Build CUDA generico (sin tuning exclusivo sm_120a).`r`n" +
        "- Puede ir ligeramente detras del ultimo commit fuente."
    }
    $gbPre.Controls.Add($lblPreInfo)

    $btnPre = New-Object Windows.Forms.Button
    $btnPre.Text = if ($en) { "DOWNLOAD PREBUILT (FAST)" } else { "DESCARGAR PRECOMPILADO (RAPIDO)" }
    $btnPre.Location = New-Object Drawing.Point(15, 248); $btnPre.Size = New-Object Drawing.Size(380, 38)
    $btnPre.BackColor = [Drawing.Color]::Gold; $btnPre.ForeColor = [Drawing.Color]::Black; $btnPre.FlatStyle = "Flat"
    $btnPre.Font = New-Object Drawing.Font("Segoe UI", 9.5, [Drawing.FontStyle]::Bold)
    $btnPre.Enabled = [bool]($script:PREBUILT_ZIP_URL)
    $btnPre.Add_Click({ $sForm.Tag = "PREBUILT"; $sForm.Close() })
    $gbPre.Controls.Add($btnPre)

    # Changelog / Mejoras
    $lblNotes = New-Object Windows.Forms.Label
    $lblNotes.Location = New-Object Drawing.Point(20, 362); $lblNotes.Size = New-Object Drawing.Size(840, 22)
    $lblNotes.ForeColor = [Drawing.Color]::LightGoldenrodYellow; $lblNotes.Font = New-Object Drawing.Font("Segoe UI", 9, [Drawing.FontStyle]::Bold)
    $lblNotes.Text = if ($en) { "Changes / Improvements introduced in update:" } else { "Mejoras y cambios introducidos en la actualizacion:" }
    $sForm.Controls.Add($lblNotes)

    $txtNotes = New-Object Windows.Forms.TextBox
    $txtNotes.Multiline = $true; $txtNotes.ReadOnly = $true; $txtNotes.ScrollBars = "Vertical"
    $txtNotes.Location = New-Object Drawing.Point(20, 388); $txtNotes.Size = New-Object Drawing.Size(840, 175)
    $txtNotes.BackColor = [Drawing.Color]::FromArgb(15, 15, 18); $txtNotes.ForeColor = [Drawing.Color]::LightGray
    $txtNotes.Font = New-Object Drawing.Font("Consolas", 9)
    $notesText = @()
    if ($script:UPSTREAM_NOTES) { $notesText += "=== UPSTREAM SOURCE ($($script:UPSTREAM_HASH) | $($script:UPSTREAM_DATE)) ===`r`n$($script:UPSTREAM_NOTES)" }
    else { $notesText += "=== UPSTREAM SOURCE ($($script:UPSTREAM_HASH) | $($script:UPSTREAM_DATE)) ===`r`n(Sin commits nuevos pendientes)" }
    if ($script:PREBUILT_TAG) { $notesText += "`r`n=== PREBUILT RELEASE ($($script:PREBUILT_TAG) | $($script:PREBUILT_DATE)) ===`r`n$($script:PREBUILT_NOTES)" }
    $txtNotes.Text = ($notesText -join "`r`n")
    $sForm.Controls.Add($txtNotes)

    $btnCancelU = New-Object Windows.Forms.Button
    $btnCancelU.Text = if ($en) { "Cancel" } else { "Cancelar" }
    $btnCancelU.Location = New-Object Drawing.Point(740, 574); $btnCancelU.Size = New-Object Drawing.Size(120, 34)
    $btnCancelU.BackColor = [Drawing.Color]::FromArgb(65, 65, 70); $btnCancelU.ForeColor = [Drawing.Color]::White; $btnCancelU.FlatStyle = "Flat"
    $btnCancelU.Add_Click({ $sForm.Close() })
    $sForm.Controls.Add($btnCancelU)

    $sForm.ShowDialog($form) | Out-Null
    if ($sForm.Tag -eq "SOURCE") {
        Show-UpdateProgressDialog -Mode "source"
    }
    elseif ($sForm.Tag -eq "PREBUILT") {
        Show-UpdateProgressDialog -Mode "prebuilt" -PrebuiltZipUrl $script:PREBUILT_ZIP_URL -PrebuiltCudartUrl $script:PREBUILT_CUDART_URL
    }
}

$btnUpdate.Add_Click({
    Show-UpdateSelectorDialog
})

$form.Add_Shown({
    if (-not $Headless -and -not $Test) {
        Start-VersionCheckAsync
    }
})

Set-UiLanguage $script:UI_LANG

$btn.Add_Click({
        if ($dgv.SelectedRows.Count -eq 0) { return }
        $conf = @{ ModelRoot = $txtPath.Text; HermesConfig = $txtHermes.Text; ExposeLan = $chkLan.Checked; Language = $script:UI_LANG }
        $conf | ConvertTo-Json | Out-File $CONFIG_PATH -Force
        $modelPath = $dgv.SelectedRows[0].Cells[6].Value
        if ($modelPath) { Save-CurrentModelProfile $modelPath }
        $ctx = $cCtx.SelectedItem.Split(" ")[0]; $ngl = $cGpu.SelectedItem.Split(" ")[0]; $np = $cPar.SelectedItem.Split(" ")[0]
        $ub = if ($cBat.SelectedIndex -eq 0) { "Default" } else { [string]$cBat.SelectedItem }
        $kvRaw = $cKv.SelectedItem.Split(" ")[0]  # e.g. "q4_0", "f16"
        $kvDRaw = if ($cKvD.SelectedIndex -eq 0) { "default" } else { $cKvD.SelectedItem }
        $mtpVal = if ($chkMtp.Checked) { "1" }else { "0" }
        $dsparkVal = if ($chkDspark.Checked -and $chkDspark.Enabled) { "1" } else { "0" }
        # DSpark tiene prioridad sobre DFlash: el .bat detecta "dspark" en el path
        # y lanza --spec-type draft-dspark --spec-draft-n-max 3 --model-draft <path>
        $draftPath = if ($dsparkVal -eq "1") { Get-DsparkPath $modelPath } else { if ($chkDflash.Checked) { Get-DflashPath $modelPath } else { "" } }
        # El .bat decide activar el drafter con VAL_DFLASH==1 y distingue dspark/dflash
        # por el path. Si DSpark está activo, dflash debe ser "1" para que el .bat lo lance.
        $dflashVal = if ($dsparkVal -eq "1" -or $chkDflash.Checked) { "1" } else { "0" }
        $mmprojVal = if ($chkMmproj.Checked -and $chkMmproj.Enabled) { "1" } else { "0" }
        $mmprojPath = if ($mmprojVal -eq "1") { Get-MmprojPath $modelPath } else { "" }
        $lan = if ($chkLan.Checked) { "1" }else { "0" }
        $tavily = if ($chkTavily.Checked) { "1" }else { "0" }
        $inv = [System.Globalization.CultureInfo]::InvariantCulture
        $tempVal = (($sTemp.Track.Value * $sTemp.Step).ToString($sTemp.Format, $inv)).Replace(',', '.')
        $topPVal = (($sTopP.Track.Value * $sTopP.Step).ToString($sTopP.Format, $inv)).Replace(',', '.')
        $topKVal = (($sTopK.Track.Value * $sTopK.Step).ToString($sTopK.Format, $inv)).Replace(',', '.')
        $minPVal = (($sMinP.Track.Value * $sMinP.Step).ToString($sMinP.Format, $inv)).Replace(',', '.')
        $presenceVal = (($sPresence.Track.Value * $sPresence.Step).ToString($sPresence.Format, $inv)).Replace(',', '.')
        $repeatVal = (($sRepeat.Track.Value * $sRepeat.Step).ToString($sRepeat.Format, $inv)).Replace(',', '.')
        $state = @{
            mode    = "gui"
            config  = @{
                modelPath  = $modelPath
                ctx        = $ctx
                ngl        = $ngl
                np         = $np
                ub         = $ub
                kv         = $kvRaw
                kvD        = $kvDRaw
                mtp        = $mtpVal
                draftMax   = $cMtpMax.SelectedItem.Split(" ")[0]
                draftPMin  = $cMtpPMin.SelectedItem.Split(" ")[0]
                dflash     = $dflashVal
                dspark     = $dsparkVal
                draftPath  = $draftPath
                mmproj     = $mmprojVal
                mmprojPath = $mmprojPath
                temp       = $tempVal
                topP       = $topPVal
                topK       = $topKVal
                minP       = $minPVal
                presenceP  = $presenceVal
                repeatP    = $repeatVal
                hermesCfg         = $txtHermes.Text
                lan               = $lan
                tavily            = $tavily
                threads           = if ($cThreads.SelectedIndex -gt 0) { [string]$cThreads.SelectedItem } else { "" }
                nCpuMoe           = if ($chkCpuMoe.Checked -and $txtCpuMoe.Text.Trim() -ne "") { $txtCpuMoe.Text.Trim() } else { "" }
                loadMode          = if ($cLoadMode.SelectedIndex -gt 0) { [string]$cLoadMode.SelectedItem } else { "" }
                lazyMode          = if ($cLazyMode.SelectedIndex -gt 0) { [string]$cLazyMode.SelectedItem } else { "" }
                overrideTensor    = $txtOverrideTensor.Text.Trim()
                moeCacheMib       = $txtMoeCache.Text.Trim()
                reasoning         = if ($cReasoning.SelectedIndex -eq 0) { "auto" } else { [string]$cReasoning.SelectedItem }
                reasoningPreserve = if ($chkReasoningPreserve.Checked) { "1" } else { "0" }
                reasoningFormat   = if ($cReasoningFormat.SelectedIndex -eq 0) { "auto" } else { [string]$cReasoningFormat.SelectedItem }
                reasoningBudget   = if ($txtReasoningBudget.Text.Trim() -ne "") { $txtReasoningBudget.Text.Trim() } else { "512" }
            }
            updated = (Get-Date -Format "yyyy-MM-dd HH:mm:ss")
        }
        $state | ConvertTo-Json | Out-File $LAUNCH_STATE -Force -Encoding utf8
        $form.DialogResult = [Windows.Forms.DialogResult]::OK; $form.Close()
    })
$form.Controls.Add($btn)

# ── Modo Headless (CLI/API: simula el dashboard sin abrir GUI) ──
if ($Headless) {
    if ($Status) {
        if (Test-Path $LAUNCH_STATE) {
            $s = Get-Content $LAUNCH_STATE -Raw | ConvertFrom-Json
            "MODE: $($s.mode)"
            "CONFIG: $($s.config.modelPath) | ctx=$($s.config.ctx) ngl=$($s.config.ngl) np=$($s.config.np) ub=$($s.config.ub) kv=$($s.config.kv) kvd=$($s.config.kvD) mtp=$($s.config.mtp) dflash=$($s.config.dflash) draft=$($s.config.draftPath) temp=$($s.config.temp) topP=$($s.config.topP) topK=$($s.config.topK) minP=$($s.config.minP) presence=$($s.config.presenceP) repeat=$($s.config.repeatP) lan=$($s.config.lan) tavily=$($s.config.tavily)"
            "UPDATED: $($s.updated)"
        }
        else {
            "MODE: none (no launch_state.json)"
        }
        $portOpen = Test-NetConnection -ComputerName 127.0.0.1 -Port $Port -WarningAction SilentlyContinue -InformationLevel Quiet
        "SERVER: $portOpen ($Port)"
        exit 0
    }
    if ($WaitReady) {
        $deadline = (Get-Date).AddSeconds($TimeoutSec)
        while ((Get-Date) -lt $deadline) {
            if (Test-NetConnection -ComputerName 127.0.0.1 -Port $Port -WarningAction SilentlyContinue -InformationLevel Quiet) {
                "READY: server respondiendo en 127.0.0.1:$Port"
                exit 0
            }
            Start-Sleep -Seconds 2
        }
        "TIMEOUT: server no respondio en $TimeoutSec segundos"
        exit 1
    }
    if (-not $ModelPath) { Write-Error "Headless requiere -ModelPath (o -Status / -WaitReady)"; exit 1 }
    if (-not (Test-Path $ModelPath)) { Write-Error "Modelo no encontrado: $ModelPath"; exit 1 }
    if (-not $HermesCfg) { $HermesCfg = $HERMES_CFG }
    $mtpVal = $Mtp
    if ($mtpVal -eq "auto") { $mtpVal = if (Get-MtpCapable $ModelPath) { "1" } else { "0" } }
    $isMuseH = Get-MuseCapable $ModelPath
    $dflashVal = $Dflash
    if ($dflashVal -eq "auto") { $dflashVal = if ($isMuseH) { "1" } else { "0" } }
    $draftPathH = $DraftPath
    if ($dflashVal -eq "1" -and -not $draftPathH) { $draftPathH = Get-DflashPath $ModelPath }
    if ($isMuseH) { $mtpVal = "0" }
    # Sampling recomendado por Meta para Muse Glimmer: temp 1.0 / top_p 0.95 / top_k 64
    # (solo si el usuario no los seteo explicitamente)
    $tempH = $Temp; $topPH = $TopP; $topKH = $TopK
    if ($isMuseH -and $Temp -eq "0.4" -and $TopK -eq "20") {
        $tempH = "1.0"; $topPH = "0.95"; $topKH = "64"
    }
    $lanVal = if ($Lan) { "1" } else { "0" }
    $tavilyVal = if ($Tavily) { "1" } else { "0" }
    $isQwen4H = ($ModelPath -match "qwen4[-_ ]?35b[-_ ]?a3b")
    $isQwen4IQ4XS_H = ($isQwen4H -and ($ModelPath -match "iq4[_-]?xs"))
    $isQwen4IQ3_H = ($isQwen4H -and ($ModelPath -match "iq3"))
    $isQwen38IQ3_H = ($ModelPath -match "qwen3\.?8[-_ ]?27b") -and ($ModelPath -match "iq3")
    $threadsH = if ($isQwen4IQ4XS_H -or $isQwen4IQ3_H) { "12" } else { "" }
    $nCpuMoeH = if ($isQwen4IQ4XS_H) { "14" } elseif ($isQwen4IQ3_H) { "10" } else { "" }
    $loadModeH = if ($isQwen4IQ4XS_H -or $isQwen4IQ3_H) { "mmap" } else { "" }
    $lazyModeH = if ($isQwen4IQ4XS_H -or $isQwen4IQ3_H) { "on" } else { "" }
    $otH = if ($isQwen4IQ4XS_H -or $isQwen4IQ3_H) { "per_layer_token_embd=CPU" } else { "" }
    $moeCacheH = if ($isQwen4IQ4XS_H) { "0" } elseif ($isQwen4IQ3_H) { "auto" } else { "" }
    $reasH = if ($isQwen4IQ4XS_H -or $isQwen4IQ3_H) { "on" } else { "auto" }
    $reasPresH = "1"
    $reasFmtH = if ($isQwen4IQ4XS_H -or $isQwen4IQ3_H -or $isQwen38IQ3_H) { "deepseek" } else { "auto" }
    $reasBudH = if ($isQwen4IQ4XS_H) { "2048" } elseif ($isQwen4IQ3_H -or $isQwen38IQ3_H) { "512" } else { "512" }
    if ($isQwen4IQ4XS_H -and $Temp -eq "0.4") { $tempH = "0.7" }
    elseif ($isQwen4IQ3_H -and $Temp -eq "0.4") { $tempH = "1.0" }
    if (($isQwen4IQ4XS_H -or $isQwen4IQ3_H) -and $Ub -eq "Default") { $Ub = "1024" }
    if (($isQwen4IQ3_H -or $isQwen38IQ3_H) -and $Mtp -eq "auto") { $mtpVal = "1" }
    elseif ($isQwen4IQ4XS_H -and $Mtp -eq "auto") { $mtpVal = "0" }
    $state = @{
        mode    = "headless"
        config  = @{
            modelPath         = $ModelPath
            ctx               = $Ctx
            ngl               = $Ngl
            np                = $Np
            ub                = $Ub
            kv                = $Kv
            kvD               = $KvD
            mtp               = $mtpVal
            draftMax          = if ($isQwen4IQ4XS_H -or $isQwen4IQ3_H) { "3" } else { "2" }
            draftPMin         = "0.00"
            dflash            = $dflashVal
            draftPath         = $draftPathH
            mmproj            = "0"
            mmprojPath        = ""
            temp              = $tempH
            topP              = $topPH
            topK              = $topKH
            minP              = $MinP
            presenceP         = $PresenceP
            repeatP           = $RepeatP
            hermesCfg         = $HermesCfg
            lan               = $lanVal
            tavily            = $tavilyVal
            threads           = $threadsH
            nCpuMoe           = $nCpuMoeH
            loadMode          = $loadModeH
            lazyMode          = $lazyModeH
            overrideTensor    = $otH
            moeCacheMib       = $moeCacheH
            reasoning         = $reasH
            reasoningPreserve = $reasPresH
            reasoningFormat   = $reasFmtH
            reasoningBudget   = $reasBudH
        }
        updated = (Get-Date -Format "yyyy-MM-dd HH:mm:ss")
    }
    $state | ConvertTo-Json | Out-File $LAUNCH_STATE -Force -Encoding utf8
    "HEADLESS OK: config escrita en launch_state.json"
    "MODO: el bat saltara la GUI y lanzara con esta config"
    exit 0
}

# ── Modo Test ──
if ($Test) {
    if ($dgv.Rows.Count -eq 0) { Write-Error "No modelos"; exit 1 }
    $lanStr = if ($EXPOSE_LAN) { "1" }else { "0" }
    $testPath = $dgv.Rows[0].Cells[6].Value
    $state = @{
        mode    = "test"
        config  = @{
            modelPath  = $testPath
            ctx        = "131072"
            ngl        = "99"
            np         = "1"
            ub         = "Default"
            kv         = "q4_0"
            kvD        = "default"
            mtp        = if (Get-MtpCapable $testPath) { "1" } else { "0" }
            dflash     = if (Get-MuseCapable $testPath) { "1" } else { "0" }
            draftPath  = if (Get-MuseCapable $testPath) { Get-DflashPath $testPath } else { "" }
            mmproj     = "0"
            mmprojPath = ""
            temp       = "0.4"
            topP       = "0.95"
            topK       = "20"
            minP       = "0.0"
            presenceP  = "0.0"
            repeatP    = "1.0"
            hermesCfg  = $HERMES_CFG
            lan        = $lanStr
            tavily     = "0"
        }
        updated = (Get-Date -Format "yyyy-MM-dd HH:mm:ss")
    }
    $state | ConvertTo-Json | Out-File $LAUNCH_STATE -Force -Encoding utf8
    exit 0
}

$form.ShowDialog() | Out-Null
