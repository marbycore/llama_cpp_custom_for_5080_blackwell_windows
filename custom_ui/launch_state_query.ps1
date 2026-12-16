param([string]$Query)

$path = Join-Path $PSScriptRoot "launch_state.json"

if ($Query -eq "mode") {
    if (-not (Test-Path $path)) { "none"; exit 0 }
    $s = Get-Content $path -Raw | ConvertFrom-Json
    $s.mode
    exit 0
}

if ($Query -eq "reset") {
    if (Test-Path $path) {
        $s = Get-Content $path -Raw | ConvertFrom-Json
        $s.mode = "gui"
        $s | ConvertTo-Json | Out-File $path -Force -Encoding utf8
    }
    exit 0
}

if (-not (Test-Path $path)) { exit 1 }
$s = Get-Content $path -Raw | ConvertFrom-Json
if ($Query -eq "extra") {
    $thr  = if ($s.config.threads) { $s.config.threads } else { "none" }
    $moe  = if ($s.config.nCpuMoe) { $s.config.nCpuMoe } else { "none" }
    $lmod = if ($s.config.loadMode) { $s.config.loadMode } else { "none" }
    $lzmd = if ($s.config.lazyMode) { $s.config.lazyMode } else { "none" }
    $ot   = if ($s.config.overrideTensor) { $s.config.overrideTensor } else { "none" }
    $mcb  = if ($null -ne $s.config.moeCacheMib -and "$($s.config.moeCacheMib)" -ne "") { "$($s.config.moeCacheMib)" } else { "none" }
    $reas = if ($s.config.reasoning) { $s.config.reasoning } else { "auto" }
    $rprs = if ($null -ne $s.config.reasoningPreserve -and "$($s.config.reasoningPreserve)" -ne "") { "$($s.config.reasoningPreserve)" } else { "1" }
    $rfmt = if ($s.config.reasoningFormat) { $s.config.reasoningFormat } else { "auto" }
    $rbud = if ($null -ne $s.config.reasoningBudget -and "$($s.config.reasoningBudget)" -ne "") { "$($s.config.reasoningBudget)" } else { "512" }
    "$thr|$moe|$lmod|$lzmd|$ot|$mcb|$reas|$rprs|$rfmt|$rbud"
    exit 0
}
$draftPath = if ($s.config.draftPath) { $s.config.draftPath } else { "none" }
$mmprojPath = if ($s.config.mmprojPath) { $s.config.mmprojPath } else { "none" }
"$($s.config.modelPath)|$($s.config.ctx)|$($s.config.ngl)|$($s.config.np)|$($s.config.ub)|$($s.config.hermesCfg)|$($s.config.lan)|$($s.config.tavily)|$($s.config.kv)|$($s.config.kvD)|$($s.config.mtp)|$($s.config.draftMax)|$($s.config.draftPMin)|$($s.config.temp)|$($s.config.topP)|$($s.config.topK)|$($s.config.minP)|$($s.config.presenceP)|$($s.config.repeatP)|$($s.config.dflash)|$draftPath|$($s.config.mmproj)|$mmprojPath"
