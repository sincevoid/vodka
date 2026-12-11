<#
.SYNOPSIS
  Compara duas ou mais sessões do profile-run.ps1 lado a lado, pelo metrics.json de cada uma.

.EXAMPLE
  .\scripts\profile-compare.ps1 2026-12-11_1700-full, 2026-12-11_1715-full-fg-off
  Aceita o nome da pasta (em <DevDir>\profiles) ou o caminho completo. A primeira é a referência.
#>
param(
    [Parameter(Mandatory, Position = 0)][string[]]$Runs,
    [string]$DevDir = 'V:\vodka-dev',
    [int]$MinWindows = 3
)

[Threading.Thread]::CurrentThread.CurrentCulture = [Globalization.CultureInfo]::InvariantCulture
$dirs = New-Object System.Collections.Generic.List[string]
$data = foreach ($r in $Runs) {
    $dir = if (Test-Path $r) { (Resolve-Path $r).Path } else { Join-Path $DevDir "profiles\$r" }
    $file = Join-Path $dir 'metrics.json'
    if (-not (Test-Path $file)) { throw "Sem metrics.json em $dir (sessão anterior ao profile-run atual?)" }
    $dirs.Add($dir)
    Get-Content $file -Raw | ConvertFrom-Json
}

# Linhas: rótulo, caminho no metrics.json, se mais alto é melhor (para a seta).
$rows = @(
    @('FG', 'config.frame_generation', $null), @('Reflex', 'config.reflex', $null), @('RR', 'config.ray_reconstruction', $null),
    @('Upscaler', 'config.upscaler_mode', $null), @('RT', 'config.rt', $null), @('VSync', 'config.vsync', $null),
    @('FPS médio', 'fps.fps_avg', $true), @('FPS mediano', 'fps.fps_median', $true), @('FPS 10 % piores', 'fps.fps_p10', $true),
    @('FPS mínimo', 'fps.fps_min', $true), @('Janelas em jogo', 'fps.windows', $null), @('Janelas 4-7k', 'fps_by_draws_windows.4-7k', $null), @('Janelas 7-9k', 'fps_by_draws_windows.7-9k', $null), @('Janelas 9-11k', 'fps_by_draws_windows.9-11k', $null), @('Janelas 11k+', 'fps_by_draws_windows.11k+', $null), @('FPS cena 4-7k draws', 'fps_by_draws.4-7k', $true),
    @('FPS cena 7-9k draws', 'fps_by_draws.7-9k', $true), @('FPS cena 9-11k draws', 'fps_by_draws.9-11k', $true), @('FPS cena 11k+ draws', 'fps_by_draws.11k+', $true), @('ms/frame', 'fps.ms_avg', $false), @('CPU preparando (ms)', 'fps.prep_ms_avg', $false),
    @('Trabalho GPU (ms)', 'gpu.work_ms', $false), @('Entre listas (ms)', 'gpu.between_lists_ms', $false),
    @('Relatórios de GPU', 'gpu.reports', $null), @('Lista rodando (% do tempo da fila)', 'gpu.busy_pct', $null), @('DLSS RR (ms)', 'gpu.dlss_rr_ms', $false),
    @('Draws (ms)', 'gpu.draws_ms', $false), @('Compute na fila gráfica (ms)', 'gpu.compute_ms', $false),
    @('Depois do compute (ms)', 'gpu.after_compute_ms', $false),
    @('Camada (ms)', 'gpu.layer_ms', $false), @('Fila de compute (ms)', 'gpu.compute_queue_ms', $null), @('Fila de compute (tipos de passe)', 'gpu.compute_queue_kinds', $null),
    @('Recording threads', 'config.subrender_workers', $null), @('Async compute (toggle)', 'config.async_compute', $null), @('Uma fila só', 'config.one_queue', $null),
    @('CPU processo (%)', 'system.cpu_avg', $false), @('D3D Background (% núcleo)', 'd3d_background_pct', $false),
    @('RAM em uso pico (GB)', 'system.ws_gb_max', $false), @('RAM reservada pico (GB)', 'system.private_gb_max', $false),
    @('VRAM pico (MB)', 'system.vram_mb_max', $false), @('Consumo GPU (W)', 'system.gpu_power_avg', $false),
    @('Travadas de pipeline', 'pipelines.draw_stalls', $false), @('Avisos', 'warnings', $false)
)

function Get-Value($obj, $path) { foreach ($p in $path -split '\.') { if ($null -eq $obj) { return $null }; $obj = $obj.$p }; $obj }

$header = '| Métrica | ' + (($data | ForEach-Object { $_.name }) -join ' | ') + ' |'
$lines = @($header, (('|---' * ($data.Count + 1)) + '|'))
foreach ($row in $rows) {
    $label, $path, $higher = $row
    $base = Get-Value $data[0] $path
    $cells = for ($i = 0; $i -lt $data.Count; $i++) {
        $v = Get-Value $data[$i] $path
        if ([string]::IsNullOrEmpty("$v")) { '—'; continue }
        if ($i -gt 0 -and $null -ne $higher -and $base -is [ValueType] -and $v -is [ValueType] -and [double]$base -ne 0) {
            $delta = 100 * ([double]$v - [double]$base) / [double]$base
            $good = if ($higher) { $delta -gt 0 } else { $delta -lt 0 }
            $mark = if ([math]::Abs($delta) -lt 2) { '' } elseif ($good) { ' ✅' } else { ' 🔻' }
            '{0} ({1:+0;-0}%){2}' -f $v, $delta, $mark
        } else { "$v" }
    }
    $lines += "| $label | " + ($cells -join ' | ') + ' |'
}

# Campos de `launch` do launcher-config.json que diferem entre as sessões comparadas.
$launches = for ($i = 0; $i -lt $dirs.Count; $i++) {
    $cfgFile = Join-Path $dirs[$i] 'config\launcher-config.json'
    if (Test-Path $cfgFile) { (Get-Content $cfgFile -Raw | ConvertFrom-Json).launch } else { $null }
}
$launchKeys = @($launches | Where-Object { $null -ne $_ } | ForEach-Object { $_.PSObject.Properties.Name } | Sort-Object -Unique)
$diffLaunch = @($launchKeys | Where-Object {
    $k = $_
    $vals = @(foreach ($l in $launches) { if ($null -eq $l) { '' } else { ($l.$k | ConvertTo-Json -Compress) } })
    @($vals | Select-Object -Unique).Count -gt 1
})
if ($diffLaunch.Count) {
    $lines += '', '### Campos de `launch` diferentes entre as sessões', ''
    $lines += '| Campo (`launch`) | ' + (($data | ForEach-Object { $_.name }) -join ' | ') + ' |'
    $lines += ('|---' * ($data.Count + 1)) + '|'
    foreach ($k in $diffLaunch) {
        $vals = foreach ($l in $launches) { if ($null -eq $l -or $null -eq $l.$k) { '—' } else { "$($l.$k)" } }
        $lines += "| $k | " + ($vals -join ' | ') + ' |'
    }
}

# Comparação por células comuns (mediana da diferença por par célula+config com >= MinWindows).
function Get-Median([double[]]$vals) {
    if (-not $vals -or $vals.Count -eq 0) { return $null }
    $s = $vals | Sort-Object
    $mid = [math]::Floor($s.Count / 2)
    if ($s.Count % 2 -eq 1) { return $s[$mid] }
    return ($s[$mid - 1] + $s[$mid]) / 2.0
}
$basePairs = @{}
if ($data[0].spatial -and $data[0].spatial.pairs) {
    foreach ($p in $data[0].spatial.pairs) {
        if ([int]$p.windows -ge $MinWindows) { $basePairs["$($p.cell)|$($p.config_key)"] = $p }
    }
}
if ($basePairs.Count -gt 0 -and $data.Count -gt 1) {
    $lines += '', "### Comparação por células comuns (mediana vs $($data[0].name), ≥ $MinWindows janelas/par)", ''
    $lines += '| Sessão | Pares comuns | Δ FPS | Δ ms/frame | Δ GPU (ms) | Δ Compute (ms) | Δ Intervalo (ms) |'
    $lines += '|---|---:|---:|---:|---:|---:|---:|'
    for ($i = 1; $i -lt $data.Count; $i++) {
        $otherPairs = @{}
        if ($data[$i].spatial -and $data[$i].spatial.pairs) {
            foreach ($p in $data[$i].spatial.pairs) {
                if ([int]$p.windows -ge $MinWindows) { $otherPairs["$($p.cell)|$($p.config_key)"] = $p }
            }
        }
        $common = @($basePairs.Keys | Where-Object { $otherPairs.ContainsKey($_) })
        if ($common.Count -eq 0) {
            $lines += "| $($data[$i].name) | 0 | — | — | — | — | — |"
            continue
        }
        $medDelta = {
            param($field)
            $ds = @($common | Where-Object { $null -ne $basePairs[$_].$field -and $null -ne $otherPairs[$_].$field } | ForEach-Object { [double]$otherPairs[$_].$field - [double]$basePairs[$_].$field })
            if ($ds.Count -eq 0) { return '—' }
            '{0:+0.00;-0.00;0.00}' -f (Get-Median $ds)
        }
        $lines += "| $($data[$i].name) | $($common.Count) | $(& $medDelta 'fps_avg') | $(& $medDelta 'ms_avg') | $(& $medDelta 'gpu_work_ms') | $(& $medDelta 'gpu_compute_ms') | $(& $medDelta 'gpu_between_ms') |"
    }
}
$lines | Write-Host
