<#
.SYNOPSIS
  Abre o launcher de dev, grava uma sessão de jogo e gera um resumo detalhado para análise de desempenho.

.DESCRIPTION
  Fluxo: rode o script, dê Play no launcher, jogue a rota de teste, feche o jogo e o launcher.
  Resultado em <DevDir>\profiles\<data>-<modo>[-<label>]\:
    summary.md     o resumo legível          metrics.json  números-chave (profile-compare.ps1 lê)
    game.log       log da sessão             fps.csv       FPS a cada 5 s
    system.csv     CPU/RAM/disco/GPU         threads.csv   threads mais ocupados, por nome
    card-times.txt tempo da GPU por passe    config\       launcher-config.json e settings.ini usados

  Modos:
    full        tudo: tempo da GPU por passe, travamentos acima de 5 s, amostragem a cada 1 s (padrão)
    baseline    só FPS e amostragem a cada 5 s (o mínimo de overhead)
    card-times  + LARP_CARD_TIMES=1
    stalls      + LARP_STALL_S=5
    system      amostragem a cada 1 s e mais threads

  -Label nomeia a variante testada (ex.: fg-off), para comparar depois com profile-compare.ps1.
  LARP_PIPELINE_EXE_ID (padrão "vodka-dev") mantém o índice de pipelines entre builds de dev.
  Use -FreshPipelines depois de mexer em pipelines, shaders ou root signatures.
  -OneQueue (LARP_ONE_QUEUE=1) roda o compute do título na fila gráfica: é o que tira a fila separada.
  O toggle "Async Compute Queue" do launcher só troca o tipo D3D12 dessa fila, que continua recebendo o compute.
  -Reanalyze <pasta> refaz o resumo de uma sessão já gravada, sem abrir o jogo.

.EXAMPLE
  .\scripts\profile-run.ps1 -Label fg-off -Note "frame generation desligado, Reflex on"
#>
param(
    [ValidateSet('full', 'baseline', 'card-times', 'stalls', 'system')]
    [string]$Mode = 'full',
    [string]$Label = '',
    [string]$Note = '',
    [string]$DevDir = 'V:\vodka-dev',
    [string]$ExeId = 'vodka-dev',
    [switch]$FreshPipelines,
    [switch]$OneQueue,
    [double]$CellSize = 100,
    [ValidateSet('auto', 'x', 'y', 'z')]
    [string]$HeightAxis = 'auto',
    [int]$MinWindows = 3,
    [int]$MinCells = 3,
    [string]$Reanalyze = ''
)

$ErrorActionPreference = 'Stop'
[Threading.Thread]::CurrentThread.CurrentCulture = [Globalization.CultureInfo]::InvariantCulture
$launcher = Join-Path $DevDir 'vodka-launcher.exe'
$log = Join-Path $DevDir 'logs\launcher.log'
if ($Reanalyze) {
    $out = if (Test-Path $Reanalyze) { (Resolve-Path $Reanalyze).Path } else { Join-Path $DevDir "profiles\$Reanalyze" }
    $name = Split-Path $out -Leaf
    if (-not $PSBoundParameters.ContainsKey('Mode') -and $name -match '^[\d-]+_\d{4}-(full|baseline|card-times|stalls|system)') { $Mode = $Matches[1] }
} elseif (-not (Test-Path $launcher)) { throw "Launcher não encontrado: $launcher" }
elseif (Get-Process vodka-launcher, vodka -ErrorAction SilentlyContinue) {
    throw 'Feche o VODKA (launcher e jogo) antes de rodar a medição.'
}

if (-not $Reanalyze) {
$cardTimes = $Mode -in 'full', 'card-times'
$stallWatch = $Mode -in 'full', 'stalls'
$interval, $top = if ($Mode -in 'full', 'system') { 1, 16 } else { 5, 8 }

# O launcher repassa as variáveis LARP_* que não gerencia para o jogo.
# Cada modo define todas as variáveis, para nenhuma vazar de uma execução anterior no mesmo terminal.
$vars = @{
    LARP_PIPELINE_EXE_ID = $(if ($FreshPipelines) { $null } else { $ExeId })
    LARP_CARD_TIMES      = $(if ($cardTimes) { '1' } else { $null })
    LARP_STALL_S         = $(if ($stallWatch) { '5' } else { $null })
    LARP_ONE_QUEUE       = $(if ($OneQueue) { '1' } else { $null })
}
$saved = @{}
foreach ($k in $vars.Keys) {
    $saved[$k] = [Environment]::GetEnvironmentVariable($k)
    [Environment]::SetEnvironmentVariable($k, $vars[$k])
}

$start = if (Test-Path $log) { (Get-Item $log).Length } else { 0 }
$stamp = Get-Date -Format 'yyyy-MM-dd_HHmm'
$name = "$stamp-$Mode" + $(if ($Label) { "-$Label" } else { '' })
$out = Join-Path $DevDir "profiles\$name"
New-Item -ItemType Directory -Force $out | Out-Null

$sampler = Start-Process pwsh -WindowStyle Hidden -PassThru -ArgumentList @(
    '-NoProfile', '-File', (Join-Path $PSScriptRoot 'profile-sampler.ps1'), '-Out', $out, '-Interval', $interval, '-TopThreads', $top)

Write-Host "Modo: $Mode$(if ($Label) { " ($Label)" }). Dê Play, jogue a rota de teste (2 a 3 min) e feche o jogo e o launcher." -ForegroundColor Cyan
try { Start-Process $launcher -WorkingDirectory $DevDir -Wait }
finally { foreach ($k in $saved.Keys) { [Environment]::SetEnvironmentVariable($k, $saved[$k]) } }

# O amostrador termina sozinho quando o vodka.exe fecha.
if (-not $sampler.WaitForExit(30000)) { $sampler.Kill() }
}

# A configuração lida depois do jogo: é a que valeu nesta sessão, inclusive o que foi mudado no launcher.
# Reanalisando, só vale a cópia guardada na sessão: a configuração atual pode ser outra.
$cfgDir = Join-Path $out 'config'
New-Item -ItemType Directory -Force $cfgDir | Out-Null
$savedCfg = Join-Path $cfgDir 'launcher-config.json'
$savedIni = Join-Path $cfgDir 'settings.ini'
if ($Reanalyze) {
    if (-not (Test-Path $savedCfg)) { Write-Warning "Sessão sem cópia da configuração: ela fica como desconhecida no resumo." }
} else {
    Copy-Item (Join-Path $DevDir 'launcher-config.json') $cfgDir
    $cfgNow = Get-Content $savedCfg -Raw | ConvertFrom-Json
    $iniNow = Join-Path $cfgNow.paths.dataDir '7952987A\settings.ini'
    if (Test-Path $iniNow) { Copy-Item $iniNow $cfgDir }
}
$launcherCfg = if (Test-Path $savedCfg) { Get-Content $savedCfg -Raw | ConvertFrom-Json } else { [pscustomobject]@{ launch = [pscustomobject]@{} } }
$picture = [ordered]@{}
if (Test-Path $savedIni) {
    foreach ($l in Get-Content $savedIni) { if ($l -match '^\s*([a-z_]+)\s*=\s*(.+?)\s*$') { $picture[$Matches[1]] = $Matches[2] } }
    # Opção ausente no settings.ini é o padrão do jogo, desligada.
    if (-not $picture.Contains('frame_generation')) { $picture.frame_generation = 'off' }
}

if ($Reanalyze) { $lines = Get-Content (Join-Path $out 'game.log') } else {
# Só o trecho do log escrito nesta sessão.
$stream = [IO.File]::Open($log, 'Open', 'Read', 'ReadWrite')
$stream.Seek($start, 'Begin') | Out-Null
$text = (New-Object IO.StreamReader($stream)).ReadToEnd()
$stream.Close()
$lines = $text -split "`r?`n"
$lines | Set-Content (Join-Path $out 'game.log') -Encoding utf8
}

$metrics = [ordered]@{ name = $name; mode = $Mode; label = $Label; note = $Note }
$launch = $launcherCfg.launch
$metrics.config = [ordered]@{
    upscaler = $picture.upscaler; upscaler_mode = $picture.upscaler_mode; ray_reconstruction = $picture.ray_reconstruction
    frame_generation = $picture.frame_generation; reflex = $picture.reflex; frame_rate = $picture.frame_rate
    rt = $launch.rt; vsync = $launch.vsync; async_compute = $launch.asyncCompute; resolution = $launch.resolution
    subrender_workers = $launch.subrenderWorkers
    # Do log, e não do parâmetro: assim vale também ao reanalisar.
    one_queue = [bool]($lines -match 'host queues: one \(LARP_ONE_QUEUE=1\)')
}

$summary = @("# Perfil $name", '')
if ($Note) { $summary += "Nota: $Note", '' }
$c = $metrics.config
$summary += "Config: $($c.resolution), $($c.upscaler) $($c.upscaler_mode), RR $($c.ray_reconstruction), FG $($c.frame_generation), Reflex $($c.reflex), teto $($c.frame_rate), RT $($c.rt), VSync $($c.vsync), async compute $($c.async_compute), recording threads $($c.subrender_workers), uma fila só $($c.one_queue). Arquivos em config\."

# --- FPS (linha periódica do host: "34.1 fps, 29.3 ms/frame (4.0 ms preparing ...), 8602 draws/frame")
$fps = foreach ($l in $lines) {
    if ($l -match '^\[stderr\] (\S+) +INFO larp_gpu::host: ([\d.]+) fps, ([\d.]+) ms/frame \(([\d.]+) ms preparing.*?(\d+) draws/frame') {
        [pscustomobject]@{ time = $Matches[1]; fps = [double]$Matches[2]; ms = [double]$Matches[3]; prep_ms = [double]$Matches[4]; draws = [int]$Matches[5] }
    }
}
$fps | Export-Csv (Join-Path $out 'fps.csv') -NoTypeInformation
# Em jogo: janelas com mais de 1000 draws (menus e carregamento desenham pouco).
$play = @($fps | Where-Object { $_.draws -ge 1000 })
$summary += '', '## FPS em jogo (janelas de 5 s com ≥ 1000 draws/frame)', ''
if ($play) {
    $sorted = $play.fps | Sort-Object
    $pct = { param($p) $sorted[[math]::Min($sorted.Count - 1, [math]::Floor($p * $sorted.Count))] }
    $m = [ordered]@{
        windows = $play.Count
        fps_avg = [math]::Round(($play.fps | Measure-Object -Average).Average, 1)
        fps_median = & $pct 0.5
        fps_p10 = & $pct 0.1
        fps_min = $sorted[0]
        ms_avg = [math]::Round(($play.ms | Measure-Object -Average).Average, 2)
        prep_ms_avg = [math]::Round(($play.prep_ms | Measure-Object -Average).Average, 2)
        draws_avg = [math]::Round(($play.draws | Measure-Object -Average).Average)
    }
    $metrics.fps = $m
    $fg = switch ($c.frame_generation) { '2x' { 2 } '3x' { 3 } '4x' { 4 } default { 1 } }
    $summary += '| Métrica | Valor |', '|---|---|'
    $summary += "| Janelas | $($m.windows) |"
    $summary += "| FPS médio (quadros do jogo) | $($m.fps_avg) |"
    if ($fg -gt 1) { $summary += "| Quadros na tela, estimado (FG $($c.frame_generation)) | ~$([math]::Round($m.fps_avg * $fg)) |" }
    $summary += "| FPS mediano | $($m.fps_median) |", "| FPS 10 % piores janelas | $($m.fps_p10) |", "| FPS mínimo (janela de 5 s) | $($m.fps_min) |"
    $summary += "| ms/frame médio | $($m.ms_avg) |", "| CPU preparando o frame (ms) | $($m.prep_ms_avg) |", "| Draws/frame médio | $($m.draws_avg) |"
    # O FPS depende da cena; agrupar por draws/frame compara sessões de trajetos diferentes de forma justa.
    $buckets = [ordered]@{ '1-4k' = @(1000, 4000); '4-7k' = @(4000, 7000); '7-9k' = @(7000, 9000); '9-11k' = @(9000, 11000); '11k+' = @(11000, [int]::MaxValue) }
    $byDraws = [ordered]@{}; $byDrawsN = [ordered]@{}
    $summary += '', '### FPS por complexidade da cena (draws/frame)', '', '| Draws/frame | FPS médio | Janelas |', '|---|---|---|'
    foreach ($b in $buckets.GetEnumerator()) {
        $w = @($play | Where-Object { $_.draws -ge $b.Value[0] -and $_.draws -lt $b.Value[1] })
        if ($w) {
            $avg = [math]::Round(($w.fps | Measure-Object -Average).Average, 1)
            $byDraws[$b.Key] = $avg; $byDrawsN[$b.Key] = $w.Count
            $summary += "| $($b.Key) | $avg | $($w.Count) |"
        }
    }
    $metrics.fps_by_draws = $byDraws; $metrics.fps_by_draws_windows = $byDrawsN
} else {
    $summary += 'Nenhuma janela em jogo encontrada: o jogo chegou a abrir?'
}

# --- GPU por passe (LARP_CARD_TIMES): média dos relatórios em jogo.
# Em jogo pelo draws/frame da linha do host logo antes (a mesma janela), como no FPS: escolher pelo tempo da
# fila gráfica tiraria da média justamente as janelas em que o trabalho saiu dela para a fila de compute.
$cardLines = @($lines | Where-Object { $_ -match "the card's time by what ran" })
$winRecords = New-Object System.Collections.Generic.List[object]
$computeProgSums = @{}; $computeProgCountTotal = 0.0; $computeProgN = 0; $afterComputeTotal = 0.0
$stamp = { param($s) [datetime]::Parse($s, [Globalization.CultureInfo]::InvariantCulture, 'AdjustToUniversal') }
# Opções do settings.ini ao longo da sessão: o log de carga dá as definidas, cada troca no menu dá "de -> para".
# Uma opção em default na carga só aparece na primeira troca, e o "de" dela vale desde o início.
$menuRe = "^\[stdout\] settings +menu: (\S+) (.+?) -> (.+?), at (once|the title's frame reset|the next start)"
$optDefaults = @{}; $optInitial = [ordered]@{}; $optLoaded = @{}
$normOpt = {
    param($key, $v)
    if ($v -match '^(?:default|title) \((.+)\)$') { $optDefaults[$key] = $Matches[1]; return $Matches[1] }
    $v
}
foreach ($l in $lines) {
    if ($l -match '^\[stdout\] settings +\S.*options set: (.*?)(?:; fixed by the environment: (.*))?$') {
        $setPart = $Matches[1]; $fixedPart = $Matches[2]
        foreach ($item in ($setPart -split ', ')) {
            if ($item -match '^(\w+)=(.*)$') { $optInitial[$Matches[1]] = $Matches[2]; $optLoaded[$Matches[1]] = $true }
        }
        if ($fixedPart) {
            foreach ($item in ($fixedPart -split ', ')) {
                if ($item -match '^(\w+)=(.*?) \(LARP_\w+\)$') { $optInitial[$Matches[1]] = $Matches[2]; $optLoaded[$Matches[1]] = $true }
            }
        }
    } elseif ($l -match $menuRe -and $Matches[4] -ne 'the next start') {
        $k = $Matches[1]; $was = & $normOpt $k $Matches[2]; $null = & $normOpt $k $Matches[3]
        if (-not $optInitial.Contains($k)) { $optInitial[$k] = $was }
    }
}
# Na chave da config ficam de fora as opções no valor default, para a chave não depender de o .ini citar a opção.
$optKey = {
    param($o)
    @($o.Keys | Sort-Object | Where-Object {
        $v = "$($o[$_])"
        -not (($optDefaults.ContainsKey($_) -and $optDefaults[$_] -eq $v) -or (-not $optLoaded.ContainsKey($_) -and "$($optInitial[$_])" -eq $v))
    } | ForEach-Object { "$_=$($o[$_])" }) -join ' '
}
if ($cardLines) {
    $lines | Where-Object { $_ -match 'LARP_CARD_TIMES' } | Set-Content (Join-Path $out 'card-times.txt') -Encoding utf8
    $curOpts = [ordered]@{}; foreach ($k in $optInitial.Keys) { $curOpts[$k] = $optInitial[$k] }
    $pendingChanges = New-Object System.Collections.Generic.List[string]; $dirty = $false
    $sums = @{}; $csums = @{}; $n = 0; $queue = 0.0; $computeQueue = 0.0; $computeKinds = 0.0; $kinds = @(0.0, 0.0, 0.0, 0.0, 0.0); $kindN = 0
    $gapTotal = @(0.0, 0.0); $gapN = 0; $unpaired = 0; $hostTime = $null; $hostDraws = 0; $curWin = $null
    foreach ($l in $lines) {
        if ($l -match '^\[stderr\] (\S+) +INFO larp_gpu::host: ([\d.]+) fps, ([\d.]+) ms/frame \(([\d.]+) ms preparing.*?(\d+) draws/frame') {
            $hostTime = & $stamp $Matches[1]; $hostDraws = [int]$Matches[5]
            $curWin = [ordered]@{
                time = $hostTime; fps = [double]$Matches[2]; ms = [double]$Matches[3]; prep_ms = [double]$Matches[4]; draws = $hostDraws
                work_ms = $null; between_ms = $null; draws_ms = $null; compute_ms = $null; layer_ms = $null; other_ms = $null; after_compute_ms = $null
                camera = $null; camera_up = $null; cfg = $null; cfg_key = $null; has_state = $false
                opts = $null; changes = @($pendingChanges); changed = $dirty
            }
            # A linha de frame fecha a janela: o que mudou desde a anterior caiu dentro dela.
            $snap = [ordered]@{}; foreach ($k in $curOpts.Keys) { $snap[$k] = $curOpts[$k] }
            $curWin.opts = $snap; $pendingChanges.Clear(); $dirty = $false
            $winRecords.Add($curWin)
            continue
        }
        if ($l -match $menuRe) {
            if ($Matches[4] -eq 'the next start') { continue }
            $k = $Matches[1]; $was = & $normOpt $k $Matches[2]; $to = & $normOpt $k $Matches[3]
            $curOpts[$k] = $to; $pendingChanges.Add("$k`: $was → $to"); $dirty = $true
            continue
        }
        # Recriar o upscaler trava de 1 a 2,5 s: a janela não mede a config nova.
        if ($l -match "upscaler: the title made its|taken at the title's frame reset") { $dirty = $true; continue }
        if ($l -match "^\[stderr\] (\S+) +INFO larp_gpu::cardzones: the card's time by what ran.*?graphics queue ([\d.]+) ms in \d+ kinds, compute queue ([\d.]+) ms in (\d+) kinds") {
            $g = [double]$Matches[2]; $cq = [double]$Matches[3]; $ck = [int]$Matches[4]; $at = & $stamp $Matches[1]
            # O relatório sai logo atrás da linha de frame; sem ela a menos de 1 s, não dá para saber a cena.
            if ($null -eq $hostTime -or [math]::Abs(($at - $hostTime).TotalSeconds) -gt 1) { $unpaired++; continue }
            if ($null -ne $curWin) { $curWin.work_ms = $g }
            if ($hostDraws -lt 1000) { continue }
            $n++; $queue += $g; $computeQueue += $cq; $computeKinds += $ck
            if ($l -match 'by its kind as ms a frame: draws ([\d.]+), compute ([\d.]+), layer ([\d.]+), list starts ([\d.]+), other ([\d.]+)') {
                $kindN++; for ($k = 0; $k -lt 5; $k++) { $kinds[$k] += [double]$Matches[$k + 1] }
                if ($null -ne $curWin) {
                    $curWin.draws_ms = [double]$Matches[1]; $curWin.compute_ms = [double]$Matches[2]
                    $curWin.layer_ms = [double]$Matches[3]; $curWin.other_ms = [double]$Matches[4] + [double]$Matches[5]
                }
            }
            if ($l -match 'between lists in all as ms a frame: graphics queue ([\d.]+), compute queue ([\d.]+)') {
                $gapN++; $gapTotal[0] += [double]$Matches[1]; $gapTotal[1] += [double]$Matches[2]
                if ($null -ne $curWin) { $curWin.between_ms = [double]$Matches[1] }
            }
            $body = ($l -split 'the heaviest as ms a frame \(stretches a frame, the longest stretch in ms\): ', 2)[1]
            $body = ($body -split '; the draws of all pipelines', 2)[0]
            foreach ($item in $body -split '; ') {
                if ($item -notmatch '^(.*) ([\d.]+) \(([\d.]+), ([\d.]+)\)$') { continue }
                $key = $Matches[1]; $value = [double]$Matches[2]
                # O ranking do log mistura as duas filas; as da fila de compute levam o sufixo.
                if ($key.EndsWith(' (compute queue)')) { $csums[$key.Substring(0, $key.Length - 16)] += $value } else { $sums[$key] += $value }
            }
            continue
        }
        if ($l -match '^\[stderr\] (\S+) +INFO larp_gpu::cardzones: the compute dispatches on the graphics queue by program \(LARP_CARD_TIMES\).*?: [\d.]+ ms in (\d+) programs, after compute \(barriers, copies, clears\) ([\d.]+) ms; the heaviest thirty as ms a frame: (.*)$') {
            $at = & $stamp $Matches[1]
            if ($null -eq $hostTime -or [math]::Abs(($at - $hostTime).TotalSeconds) -gt 1) { continue }
            $afterMs = [double]$Matches[3]
            if ($null -ne $curWin) { $curWin.after_compute_ms = $afterMs }
            if ($hostDraws -lt 1000) { continue }
            $computeProgN++; $computeProgCountTotal += [int]$Matches[2]; $afterComputeTotal += $afterMs
            foreach ($item in ($Matches[4] -split '; ')) {
                if ($item -match '^(.+) ([\d.]+)$') { $computeProgSums[$Matches[1]] += [double]$Matches[2] }
            }
            continue
        }
        if ($l -match '^\[stderr\] (\S+) +INFO larp_gpu::cardzones: window state \(LARP_CARD_TIMES\): camera=(none|[-\d.]+,[-\d.]+,[-\d.]+)(?:, camera_up=([xyz]))?, upscaler=(\S+), render=(\d+x\d+), output=(\d+x\d+), rr=(\S+), fg=(\d+), fg_gen=(\S+), reflex=(\S+), fps_cap=(\d+)') {
            $at = & $stamp $Matches[1]
            if ($null -eq $hostTime -or [math]::Abs(($at - $hostTime).TotalSeconds) -gt 1 -or $null -eq $curWin) { continue }
            $curWin.has_state = $true
            if ($Matches[2] -ne 'none') {
                $parts = $Matches[2] -split ','
                if ($parts.Count -eq 3) { $curWin.camera = @([double]$parts[0], [double]$parts[1], [double]$parts[2]) }
            }
            if ($Matches[3]) { $curWin.camera_up = $Matches[3] }
            $fgVal = if ([int]$Matches[8] -gt 0) { "$($Matches[8])x/$($Matches[9])" } else { 'off' }
            $cfg = [ordered]@{
                upscaler = $Matches[4]; render = $Matches[5]; output = $Matches[6]
                rr = $Matches[7]; fg = $fgVal; reflex = $Matches[10]; fps_cap = [int]$Matches[11]
            }
            $cfg.options = $curWin.opts
            $curWin.cfg = $cfg
            $curWin.cfg_key = "$($cfg.upscaler) $($cfg.render)->$($cfg.output) rr=$($cfg.rr) fg=$($cfg.fg) reflex=$($cfg.reflex) cap=$($cfg.fps_cap)"
            $ok = & $optKey $curWin.opts
            if ($ok) { $curWin.cfg_key += " | $ok" }
            continue
        }
    }
    if ($n) {
        # O "graphics queue" do log é só trabalho. "between lists" é o intervalo inteiro, fora dessa soma,
        # e os "between lists: ..." são recortes dele que se sobrepõem: somá-los conta o mesmo tempo várias vezes.
        $work = $queue / $n
        # O total fora do ranking é exato; builds anteriores só têm o do ranking, que some se não couber nos 40.
        $between = if ($gapN) { $gapTotal[0] / $gapN } else { $sums['between lists'] / $n }
        $isGap = { $_.Key -like 'between lists*' }
        $listed = ($sums.GetEnumerator() | Where-Object { -not (& $isGap) } | Measure-Object Value -Sum).Sum / $n
        $metrics.gpu = [ordered]@{
            reports = $n
            reports_unpaired = $unpaired
            work_ms = [math]::Round($work, 2)
            between_lists_ms = [math]::Round($between, 2)
            between_lists_exact = [bool]$gapN
            busy_pct = [math]::Round(100 * $work / ($work + $between), 1)
            unlisted_work_ms = [math]::Round($work - $listed, 2)
            dlss_rr_ms = [math]::Round($sums['layer: DLSS Ray Reconstruction'] / $n, 2)
            rt_builds_ms = [math]::Round($sums['layer: ray-tracing structure builds'] / $n, 2)
            compute_queue_ms = [math]::Round($computeQueue / $n, 2)
            compute_queue_kinds = [math]::Round($computeKinds / $n, 1)
        }
        $gm = $metrics.gpu
        # Builds anteriores ao total por tipo não escrevem essa parte do log.
        if ($kindN) {
            $gm.draws_ms = [math]::Round($kinds[0] / $kindN, 2); $gm.compute_ms = [math]::Round($kinds[1] / $kindN, 2)
            $gm.layer_ms = [math]::Round($kinds[2] / $kindN, 2); $gm.other_ms = [math]::Round(($kinds[3] + $kinds[4]) / $kindN, 2)
        }
        if ($gapN) { $gm.compute_queue_between_ms = [math]::Round($gapTotal[1] / $gapN, 2) }
        if ($computeProgN) {
            $gm.after_compute_ms = [math]::Round($afterComputeTotal / $computeProgN, 2)
            $gm.compute_programs = [math]::Round($computeProgCountTotal / $computeProgN, 1)
            $gm.compute_top = @($computeProgSums.GetEnumerator() | Sort-Object Value -Descending | Select-Object -First 30 | ForEach-Object {
                [ordered]@{ program = $_.Key; ms = [math]::Round($_.Value / $computeProgN, 3) }
            })
        }
        $windows = if ($metrics.fps) { $metrics.fps.windows } else { 0 }
        $summary += '', "## GPU por passe (LARP_CARD_TIMES, média de $n relatórios em jogo)", ''
        $summary += "Cobertura: $n relatórios para $windows janelas de FPS em jogo$(if ($unpaired) { "; $unpaired relatórios sem linha de frame junto ficaram de fora" })."
        $summary += "Fila gráfica: trabalho **$($gm.work_ms) ms/frame**, intervalo entre listas $($gm.between_lists_ms) ms$(if (-not $gapN) { ' (do ranking do log, build antigo)' }). Uma lista roda em $($gm.busy_pct) % do tempo contado na fila."
        $summary += 'O intervalo não é GPU parada: nele cabem o trabalho da fila de compute e o do DLSS-G, que gera seus quadros no present, fora das listas.'
        $summary += "Do trabalho, $($gm.unlisted_work_ms) ms estão em passes leves demais para os 40 mais pesados do log."
        if ($kindN) { $summary += "Trabalho por tipo: draws $($gm.draws_ms) ms, compute $($gm.compute_ms) ms, camada (DLSS, RT, cópias) $($gm.layer_ms) ms, outros $($gm.other_ms) ms." }
        if ($computeProgN) {
            $summary += "Divisão do compute na fila gráfica: **$($gm.compute_ms) ms** em dispatches ($($gm.compute_programs) programas) + **$($gm.after_compute_ms) ms** depois do dispatch (barreiras, cópias, clears)."
        }
        $summary += "Fila de compute (async compute): **$($gm.compute_queue_ms) ms/frame em $($gm.compute_queue_kinds) tipos de passe**$(if ($gapN) { ", intervalo $($gm.compute_queue_between_ms) ms" }). Zero tipos quer dizer que o título não manda nada para ela: todo o compute roda em série na fila gráfica. Com tipos acima de zero ela está em uso, seja de tipo compute ou direct (toggle do launcher)."
        $summary += '', '| ms/frame | Trabalho na fila gráfica |', '|---|---|'
        $sums.GetEnumerator() | Where-Object { -not (& $isGap) } | Sort-Object Value -Descending | Select-Object -First 25 | ForEach-Object {
            $summary += "| {0:N2} | {1} |" -f ($_.Value / $n), $_.Key
        }
        if ($computeProgN -and $gm.compute_top.Count) {
            $summary += '', '| ms/frame | Compute na fila gráfica por programa (top 30) |', '|---|---|'
            foreach ($cp in $gm.compute_top) {
                $summary += "| {0:N3} | {1} |" -f $cp.ms, $cp.program
            }
        }
        if ($csums.Count) {
            $summary += '', '| ms/frame | Fila de compute (trabalho e intervalos) |', '|---|---|'
            $csums.GetEnumerator() | Sort-Object Value -Descending | Select-Object -First 15 | ForEach-Object {
                $summary += "| {0:N2} | {1} |" -f ($_.Value / $n), $_.Key
            }
        }
        $summary += '', '| ms/frame | Recorte do intervalo da fila gráfica (sobrepostos, não somar) |', '|---|---|'
        $sums.GetEnumerator() | Where-Object { $_.Key -like 'between lists:*' } | Sort-Object Value -Descending | ForEach-Object {
            $summary += "| {0:N2} | {1} |" -f ($_.Value / $n), $_.Key.Substring(15)
        }
    }
}

# --- Análise por lugar (célula do mapa) + config ativa
$stateWins = @($winRecords | Where-Object { $_.has_state })
if ($stateWins.Count -gt 0) {
    function Get-Median([double[]]$vals) {
        if (-not $vals -or $vals.Count -eq 0) { return $null }
        $s = $vals | Sort-Object
        $mid = [math]::Floor($s.Count / 2)
        if ($s.Count % 2 -eq 1) { return $s[$mid] }
        return ($s[$mid - 1] + $s[$mid]) / 2.0
    }
    $axis = $HeightAxis
    if ($axis -eq 'auto') {
        $upVotes = @($stateWins | Where-Object { $_.camera_up } | Group-Object { $_.camera_up } | Sort-Object Count -Descending)
        $axis = if ($upVotes.Count -gt 0) { $upVotes[0].Name } else { 'z' }
    }
    $hIdx = switch ($axis) { 'x' { @(1, 2) } 'y' { @(0, 2) } default { @(0, 1) } }
    $discarded = [ordered]@{ menu = 0; no_camera = 0; transition = 0 }
    $kept = New-Object System.Collections.Generic.List[object]
    # Trecho: janelas seguidas na mesma config, entre duas trocas. É a linha do tempo da sessão.
    $segments = New-Object System.Collections.Generic.List[object]
    $seg = $null; $segChanges = New-Object System.Collections.Generic.List[string]
    $prevCfg = $null
    foreach ($w in $winRecords) {
        foreach ($ch in $w.changes) { $segChanges.Add($ch) }
        if ($w.draws -lt 1000) { $discarded.menu++; $prevCfg = $null; $seg = $null; continue }
        if (-not $w.has_state -or $null -eq $w.camera) { $discarded.no_camera++; $prevCfg = $null; $seg = $null; continue }
        $c1 = [int]([math]::Floor($w.camera[$hIdx[0]] / $CellSize) * $CellSize)
        $c2 = [int]([math]::Floor($w.camera[$hIdx[1]] / $CellSize) * $CellSize)
        $cell = "$c1,$c2"
        # Só a troca de config descarta a janela: dirigindo, a célula muda a cada janela e não sobraria nenhuma.
        if ($w.changed -or $prevCfg -ne $w.cfg_key) {
            $discarded.transition++; $prevCfg = $w.cfg_key; $seg = $null; continue
        }
        $w.cell = $cell
        $kept.Add($w)
        if ($null -eq $seg -or $seg.cfg_key -ne $w.cfg_key) {
            $seg = [ordered]@{ start = $w.time; cfg_key = $w.cfg_key; changes = @($segChanges); wins = New-Object System.Collections.Generic.List[object] }
            $segments.Add($seg); $segChanges.Clear()
        }
        $seg.wins.Add($w)
    }
    $pairMap = @{}
    foreach ($w in $kept) {
        $pk = "$($w.cell)|$($w.cfg_key)"
        if (-not $pairMap.ContainsKey($pk)) { $pairMap[$pk] = New-Object System.Collections.Generic.List[object] }
        $pairMap[$pk].Add($w)
    }
    $avgField = {
        param($list, $field, $digits)
        $vals = @($list | Where-Object { $null -ne $_[$field] } | ForEach-Object { [double]$_[$field] })
        if ($vals.Count -eq 0) { return $null }
        # Mediana: uma janela com travada não puxa o valor do par (os nomes _avg ficaram dos relatórios anteriores).
        [math]::Round((Get-Median $vals), $digits)
    }
    $timeline = @(foreach ($sg in $segments) {
        $g = $sg.wins
        [ordered]@{
            start = $sg.start.ToLocalTime().ToString('HH:mm:ss'); windows = $g.Count; changes = $sg.changes; config_key = $sg.cfg_key
            cells = @($g | ForEach-Object { $_.cell } | Select-Object -Unique)
            fps = & $avgField $g 'fps' 1; ms = & $avgField $g 'ms' 2; prep_ms = & $avgField $g 'prep_ms' 2; draws = & $avgField $g 'draws' 0
            gpu_work_ms = & $avgField $g 'work_ms' 2; gpu_draws_ms = & $avgField $g 'draws_ms' 2
            gpu_compute_ms = & $avgField $g 'compute_ms' 2; gpu_layer_ms = & $avgField $g 'layer_ms' 2; gpu_between_ms = & $avgField $g 'between_ms' 2
        }
    })
    $pairs = @(foreach ($kv in $pairMap.GetEnumerator()) {
        $g = $kv.Value; $first = $g[0]
        [ordered]@{
            cell = $first.cell; config_key = $first.cfg_key; config = $first.cfg; windows = $g.Count
            fps_avg = & $avgField $g 'fps' 1; ms_avg = & $avgField $g 'ms' 2
            prep_ms_avg = & $avgField $g 'prep_ms' 2; draws_avg = & $avgField $g 'draws' 0
            gpu_work_ms = & $avgField $g 'work_ms' 2; gpu_draws_ms = & $avgField $g 'draws_ms' 2
            gpu_compute_ms = & $avgField $g 'compute_ms' 2; gpu_layer_ms = & $avgField $g 'layer_ms' 2
            gpu_after_compute_ms = & $avgField $g 'after_compute_ms' 2; gpu_between_ms = & $avgField $g 'between_ms' 2
        }
    }) | Sort-Object { $_.cell }, { $_.config_key }

    # Custo de cada opção: pares de configs que diferem em exatamente uma opção, sobre células comuns com >= MinWindows.
    $cfgsByKey = @{}
    foreach ($p in $pairs) { $cfgsByKey[$p.config_key] = $p.config }
    $cfgKeys = @($cfgsByKey.Keys | Sort-Object)
    $stateNames = @('upscaler', 'render', 'output', 'rr', 'fg', 'reflex', 'fps_cap')
    # Com as opções do .ini no log, a diferença se conta nelas; o estado medido (render, rr, fg...) é o efeito.
    $optNames = @($pairs | ForEach-Object { if ($_.config.options) { $_.config.options.Keys } } | Select-Object -Unique)
    $byOptions = $optNames.Count -gt 0
    if (-not $byOptions) { $optNames = $stateNames }
    $cfgVal = {
        param($c, $k)
        if (-not $byOptions) { return "$($c[$k])" }
        if ($c.options -and $c.options.Contains($k)) { "$($c.options[$k])" } else { 'default' }
    }
    $mainCfgKey = ($pairs | Group-Object { $_.config_key } | ForEach-Object {
        [pscustomobject]@{ key = $_.Name; wins = ($_.Group | ForEach-Object { $_.windows } | Measure-Object -Sum).Sum }
    } | Sort-Object wins -Descending | Select-Object -First 1).key
    $eligibleByKey = @{}
    $allByKey = @{}
    foreach ($p in $pairs) {
        if (-not $allByKey.ContainsKey($p.config_key)) { $allByKey[$p.config_key] = @{} }
        $allByKey[$p.config_key][$p.cell] = $p
        if ($p.windows -ge $MinWindows) {
            if (-not $eligibleByKey.ContainsKey($p.config_key)) { $eligibleByKey[$p.config_key] = @{} }
            $eligibleByKey[$p.config_key][$p.cell] = $p
        }
    }
    $optionCosts = New-Object System.Collections.Generic.List[object]
    for ($i = 0; $i -lt $cfgKeys.Count; $i++) {
        for ($j = $i + 1; $j -lt $cfgKeys.Count; $j++) {
            $kA = $cfgKeys[$i]; $kB = $cfgKeys[$j]
            # A config mais usada da sessão é sempre o "de".
            if ($kB -eq $mainCfgKey) { $kA, $kB = $kB, $kA }
            $cA = $cfgsByKey[$kA]; $cB = $cfgsByKey[$kB]
            $diffs = @($optNames | Where-Object { (& $cfgVal $cA $_) -ne (& $cfgVal $cB $_) })
            if ($diffs.Count -ne 1) { continue }
            $opt = $diffs[0]
            $effect = if ($byOptions) { @($stateNames | Where-Object { "$($cA[$_])" -ne "$($cB[$_])" } | ForEach-Object { "$_ $($cA[$_])→$($cB[$_])" }) -join ', ' } else { '' }
            $mA = $eligibleByKey[$kA]; $mB = $eligibleByKey[$kB]
            $commonEligible = if ($mA -and $mB) { @($mA.Keys | Where-Object { $mB.ContainsKey($_) } | Sort-Object) } else { @() }
            $commonAny = @($allByKey[$kA].Keys | Where-Object { $allByKey[$kB].ContainsKey($_) })
            $entry = [ordered]@{
                option = $opt; from = (& $cfgVal $cA $opt); to = (& $cfgVal $cB $opt); effect = $effect
                config_a = $kA; config_b = $kB; base_is_main = ($kA -eq $mainCfgKey)
                common_cells = $commonEligible.Count; common_cells_any = $commonAny.Count
                sufficient = ($commonEligible.Count -ge 1)
                delta_fps = $null; delta_ms = $null; delta_gpu_work_ms = $null; delta_between_ms = $null
            }
            if ($commonEligible.Count -ge 1) {
                $dFps = @($commonEligible | ForEach-Object { [double]$mB[$_].fps_avg - [double]$mA[$_].fps_avg })
                $dMs = @($commonEligible | ForEach-Object { [double]$mB[$_].ms_avg - [double]$mA[$_].ms_avg })
                $entry.delta_fps = [math]::Round((Get-Median $dFps), 2)
                $entry.delta_ms = [math]::Round((Get-Median $dMs), 2)
                $dWork = @($commonEligible | Where-Object { $null -ne $mA[$_].gpu_work_ms -and $null -ne $mB[$_].gpu_work_ms } | ForEach-Object { [double]$mB[$_].gpu_work_ms - [double]$mA[$_].gpu_work_ms })
                $dBet = @($commonEligible | Where-Object { $null -ne $mA[$_].gpu_between_ms -and $null -ne $mB[$_].gpu_between_ms } | ForEach-Object { [double]$mB[$_].gpu_between_ms - [double]$mA[$_].gpu_between_ms })
                if ($dWork.Count) { $entry.delta_gpu_work_ms = [math]::Round((Get-Median $dWork), 2) }
                if ($dBet.Count) { $entry.delta_between_ms = [math]::Round((Get-Median $dBet), 2) }
            }
            $optionCosts.Add($entry)
        }
    }

    # Células mais pesadas na config mais usada da sessão.
    $heaviest = @($pairs | Where-Object { $_.config_key -eq $mainCfgKey -and $_.windows -ge $MinWindows } | Sort-Object { $_.ms_avg } -Descending | Select-Object -First 15)
    if ($heaviest.Count -eq 0 -and $mainCfgKey) {
        $heaviest = @($pairs | Where-Object { $_.config_key -eq $mainCfgKey } | Sort-Object { $_.ms_avg } -Descending | Select-Object -First 15)
    }

    $metrics.spatial = [ordered]@{
        cell_size = $CellSize; height_axis = $axis; min_windows = $MinWindows
        windows_kept = $kept.Count; windows_discarded = $discarded
        main_config = $mainCfgKey
        option_defaults = $optDefaults
        timeline = $timeline
        pairs = @($pairs)
        option_costs = $optionCosts.ToArray()
        heaviest_cells = @($heaviest)
    }

    $summary += '', "## Análise por lugar e config (grade ${CellSize} m, eixo vertical ignorado: $axis, mínimo $MinWindows janelas/par)", ''
    $summary += "Janelas aproveitadas: **$($kept.Count)** (descartadas: $($discarded.menu) menu/carregamento, $($discarded.no_camera) sem posição, $($discarded.transition) troca de config). Pares célula+config: $($pairs.Count) ($((@($pairs | Where-Object { $_.windows -ge $MinWindows })).Count) com ≥ $MinWindows janelas)."
    $summary += 'Os valores por par e por trecho são medianas das janelas; a janela de uma troca (e a de recriação do upscaler) fica de fora.'
    if ($timeline.Count -gt 1) {
        $summary += '', '### Linha do tempo (um trecho por config, na ordem da sessão)', '', '| Início | Jan. | Mudou antes do trecho | FPS | Δ FPS | ms/frame | Draws | GPU trabalho | GPU draws | GPU compute | Camada | Célula |', '|---|---:|---|---:|---:|---:|---:|---:|---:|---:|---:|---|'
        $prevSeg = $null
        foreach ($t in $timeline) {
            $d = if ($prevSeg -and $prevSeg.fps) { '{0:+0.0;-0.0;0.0} ({1:+0;-0;0} %)' -f ($t.fps - $prevSeg.fps), (100 * ($t.fps - $prevSeg.fps) / $prevSeg.fps) } else { '—' }
            $chg = if ($t.changes.Count) { $t.changes -join '; ' } elseif ($prevSeg) { '(estado mudou sem troca no menu)' } else { 'início' }
            $summary += "| $($t.start) | $($t.windows) | $chg | $($t.fps) | $d | $($t.ms) | $($t.draws) | $($t.gpu_work_ms) | $($t.gpu_draws_ms) | $($t.gpu_compute_ms) | $($t.gpu_layer_ms) | $($t.cells -join ' ') |"
            $prevSeg = $t
        }
        $summary += '', 'Trecho com 1 ou 2 janelas é indicação, não medida; o Δ só compara lugares iguais se a célula não mudou.'
    }
    $validCosts = @($optionCosts | Where-Object { $_.sufficient } | Sort-Object { -not $_.base_is_main }, option)
    if ($validCosts.Count) {
        $summary += '', '### Custo por opção (mediana da diferença nas células comuns)', '', '| Opção | De → Para | Efeito medido | Células | Δ FPS | Δ ms/frame | Δ GPU (ms) | Δ Intervalo (ms) |', '|---|---|---|---|---:|---:|---:|---:|'
        foreach ($oc in $validCosts) {
            $gw = if ($null -ne $oc.delta_gpu_work_ms) { '{0:+0.00;-0.00;0.00}' -f $oc.delta_gpu_work_ms } else { '—' }
            $gb = if ($null -ne $oc.delta_between_ms) { '{0:+0.00;-0.00;0.00}' -f $oc.delta_between_ms } else { '—' }
            $summary += "| $($oc.option) | $($oc.from) → $($oc.to) | $($oc.effect) | $($oc.common_cells) | $("{0:+0.00;-0.00;0.00}" -f $oc.delta_fps) | $("{0:+0.00;-0.00;0.00}" -f $oc.delta_ms) | $gw | $gb |"
        }
    } else {
        $summary += '', 'Nenhuma comparação de opção isolada atingiu células comuns com o mínimo de janelas nesta sessão.'
    }
    if ($optionCosts.Count) {
        $summary += '', '### Cobertura das comparações de opção única', '', "| Opção | De → Para | Células válidas (≥ $MinWindows jan.) | Células tocadas | Status |", '|---|---|---:|---:|---|'
        foreach ($oc in $optionCosts) {
            $st = if ($oc.common_cells -ge $MinCells) { 'ok' } elseif ($oc.sufficient) { 'poucas células' } else { 'insuficiente' }
            $summary += "| $($oc.option) | $($oc.from) → $($oc.to) | $($oc.common_cells) | $($oc.common_cells_any) | $st |"
        }
    }
    if ($heaviest.Count) {
        $summary += '', "### Células mais pesadas (config mais usada: ``$mainCfgKey``)", '', '| Célula | Janelas | FPS | ms/frame | Draws | GPU draws | GPU compute | Camada | Intervalo |', '|---|---:|---:|---:|---:|---:|---:|---:|---:|'
        foreach ($hc in $heaviest) {
            $summary += "| $($hc.cell) | $($hc.windows) | $($hc.fps_avg) | $($hc.ms_avg) | $($hc.draws_avg) | $($hc.gpu_draws_ms) | $($hc.gpu_compute_ms) | $($hc.gpu_layer_ms) | $($hc.gpu_between_ms) |"
        }
    }
} else {
    $summary += '', '## Análise por lugar e config', '', 'Sem dados de posição/estado nesta sessão (build anterior ou sem `LARP_CARD_TIMES`).'
}
# --- Pipelines e travamentos
$made = $lines | Select-String 'every queued one is made.*made=(\d+) skipped_with_blob=(\d+)' | Select-Object -Last 1
$held = $lines | Select-String 'it was held until every queued pipeline was made queued_at_its_start=(\d+) ms=(\d+)' | Select-Object -Last 1
$pstalls = @($lines | Select-String 'pipeline: stall on draw/dispatch ms=(\d+).*made_here=true' | ForEach-Object { [int]$_.Matches[0].Groups[1].Value })
$longStalls = @($lines | Where-Object { $_ -match ' WARN .*stall' })
$metrics.pipelines = [ordered]@{
    made = $(if ($made) { [int]$made.Matches[0].Groups[1].Value })
    from_disk = $(if ($made) { [int]$made.Matches[0].Groups[2].Value })
    held_ms = $(if ($held) { [int]$held.Matches[0].Groups[2].Value })
    draw_stalls = $pstalls.Count
    draw_stall_ms_total = ($pstalls | Measure-Object -Sum).Sum
    draw_stall_ms_max = ($pstalls | Measure-Object -Maximum).Maximum
    long_stalls = $longStalls.Count
}
$pm = $metrics.pipelines
$summary += '', '## Pipelines e travamentos', ''
if ($made) { $summary += "- Pipelines: $($pm.made) feitos, $($pm.from_disk) vindos do disco ($($pm.made - $pm.from_disk) compilados nesta sessão)." }
if ($held) { $summary += "- Espera na barra de pipelines: $([math]::Round($pm.held_ms / 1000)) s." }
$summary += "- Travadas por pipeline novo em jogo: $($pm.draw_stalls), somando $([int]$pm.draw_stall_ms_total) ms (maior: $([int]$pm.draw_stall_ms_max) ms)."
$summary += "- Travamentos longos (LARP_STALL_S): $($pm.long_stalls)."

# --- CPU, RAM, disco e GPU (amostrador)
$sysFile = Join-Path $out 'system.csv'
if (Test-Path $sysFile) {
    $sys = @(Import-Csv $sysFile | Where-Object { $_.gpu_util -ne '' -and [double]$_.gpu_util -ge 50 })
    if ($sys) {
        function Stat($col, $fn) { [math]::Round(($sys | ForEach-Object { [double]$_.$col } | Measure-Object -Average -Maximum -Minimum).$fn, 2) }
        $metrics.system = [ordered]@{
            cpu_avg = Stat proc_cpu_pct Average; cpu_max = Stat proc_cpu_pct Maximum; max_core_avg = Stat max_core_pct Average
            private_gb_max = Stat private_gb Maximum; ws_gb_max = Stat ws_gb Maximum; sys_avail_gb_min = Stat sys_avail_gb Minimum
            hard_faults_avg = Stat hard_faults_s Average; disk_busy_avg = Stat disk_busy_pct Average; read_mb_s_avg = Stat proc_read_mb_s Average
            gpu_util_avg = Stat gpu_util Average; vram_mb_max = Stat vram_mb Maximum; gpu_clock_avg = Stat gpu_clock_mhz Average
            gpu_power_avg = Stat gpu_power_w Average; gpu_temp_max = Stat gpu_temp_c Maximum
        }
        $s = $metrics.system
        $summary += '', "## CPU, RAM, disco e GPU ($($sys.Count) amostras em jogo, GPU ≥ 50 %)", '', '| Métrica | Média | Pico/mín. |', '|---|---|---|'
        $summary += "| CPU do processo (% do total) | $($s.cpu_avg) | $($s.cpu_max) |"
        $summary += "| Núcleo mais ocupado (%) | $($s.max_core_avg) | $(Stat max_core_pct Maximum) |"
        $summary += "| RAM em uso (working set, GB) | $(Stat ws_gb Average) | $($s.ws_gb_max) |"
        $summary += "| RAM reservada (privada, GB) | $(Stat private_gb Average) | $($s.private_gb_max) |"
        $summary += "| RAM livre no sistema (GB) | $(Stat sys_avail_gb Average) | mín. $($s.sys_avail_gb_min) |"
        $summary += "| Hard faults/s | $($s.hard_faults_avg) | $(Stat hard_faults_s Maximum) |"
        $summary += "| Disco ocupado (%) | $($s.disk_busy_avg) | $(Stat disk_busy_pct Maximum) |"
        $summary += "| Leitura do processo (MB/s) | $($s.read_mb_s_avg) | $(Stat proc_read_mb_s Maximum) |"
        $summary += "| GPU, nvidia-smi (%) | $($s.gpu_util_avg) | $(Stat gpu_util Maximum) |"
        $summary += "| VRAM (MB) | $(Stat vram_mb Average) | $($s.vram_mb_max) |"
        $summary += "| Clock da GPU (MHz) | $($s.gpu_clock_avg) | $(Stat gpu_clock_mhz Maximum) |"
        $summary += "| Consumo da GPU (W) | $($s.gpu_power_avg) | $(Stat gpu_power_w Maximum) |"
        $summary += "| Temperatura da GPU (°C) | $(Stat gpu_temp_c Average) | $($s.gpu_temp_max) |"
    }
    $thr = Import-Csv (Join-Path $out 'threads.csv') -ErrorAction SilentlyContinue
    # Só os instantes em jogo, como na tabela acima: o carregamento e a barra de pipelines distorcem os threads.
    if ($sys) { $inGame = @{}; $sys | ForEach-Object { $inGame[$_.time] = $true }; $thr = @($thr | Where-Object { $inGame[$_.time] }) }
    if ($thr) {
        $groups = $thr | Group-Object { $_.name -replace '\d+$', 'N' }
        $summary += '', '## Threads mais ocupados (% de um núcleo; números no fim do nome agrupados como N)', '', '| Thread | Qtde | Média por thread | Pico | Soma média |', '|---|---|---|---|---|'
        $rows = foreach ($g in $groups) {
            $count = @($g.Group.name | Sort-Object -Unique).Count
            $per = $g.Group | ForEach-Object { [double]$_.pct_of_core } | Measure-Object -Average -Maximum
            $samples = @($g.Group.time | Sort-Object -Unique).Count
            [pscustomobject]@{ name = $g.Name; count = $count; avg = $per.Average; max = $per.Maximum; total = ($g.Group | Measure-Object { [double]$_.pct_of_core } -Sum).Sum / [math]::Max(1, $samples) }
        }
        $rows | Sort-Object total -Descending | Select-Object -First 15 | ForEach-Object {
            $summary += "| {0} | {1} | {2:N0} | {3:N0} | {4:N0} |" -f $_.name, $_.count, $_.avg, $_.max, $_.total
        }
        $d3d = $rows | Where-Object name -eq 'D3D Background Thread N'
        if ($d3d) { $metrics.d3d_background_pct = [math]::Round($d3d.total) }
    }
}

# --- Avisos agrupados
$warns = @($lines | Where-Object { $_ -match ' (WARN|ERROR) ' })
$metrics.warnings = $warns.Count
if ($warns) {
    $summary += '', "## Avisos e erros ($($warns.Count))", ''
    $warns | ForEach-Object { ($_ -replace '^\[\w+\] \S+\s+', '' -replace '\d+', '#').Substring(0, [math]::Min(160, ($_ -replace '^\[\w+\] \S+\s+', '' -replace '\d+', '#').Length)) } |
        Group-Object | Sort-Object Count -Descending | Select-Object -First 12 | ForEach-Object { $summary += "- ($($_.Count)×) $($_.Name)" }
}

$metrics | ConvertTo-Json -Depth 6 | Set-Content (Join-Path $out 'metrics.json') -Encoding utf8
$summary | Set-Content (Join-Path $out 'summary.md') -Encoding utf8

# Arquivo acumulado regravável com os pares célula+config de todas as sessões em <DevDir>\profiles.
$profilesRoot = Join-Path $DevDir 'profiles'
if ((Test-Path $profilesRoot) -and $out.StartsWith($profilesRoot, [StringComparison]::OrdinalIgnoreCase)) {
    $acc = New-Object System.Collections.Generic.List[object]
    foreach ($mf in (Get-ChildItem $profilesRoot -Directory | Sort-Object Name | ForEach-Object { Join-Path $_.FullName 'metrics.json' } | Where-Object { Test-Path $_ })) {
        try {
            $mj = Get-Content $mf -Raw | ConvertFrom-Json
            if ($mj.spatial -and $mj.spatial.pairs) {
                foreach ($p in $mj.spatial.pairs) {
                    $acc.Add([ordered]@{
                        session = $mj.name; subrender_workers = $mj.config.subrender_workers; one_queue = $mj.config.one_queue
                        cell_size = $mj.spatial.cell_size; height_axis = $mj.spatial.height_axis
                        cell = $p.cell; config_key = $p.config_key; windows = $p.windows
                        fps_avg = $p.fps_avg; ms_avg = $p.ms_avg; prep_ms_avg = $p.prep_ms_avg
                        gpu_work_ms = $p.gpu_work_ms; gpu_draws_ms = $p.gpu_draws_ms; gpu_compute_ms = $p.gpu_compute_ms
                        gpu_layer_ms = $p.gpu_layer_ms; gpu_after_compute_ms = $p.gpu_after_compute_ms; gpu_between_ms = $p.gpu_between_ms
                    })
                }
            }
        } catch {}
    }
    $sessCount = @($acc | ForEach-Object { $_.session } | Select-Object -Unique).Count
    $idx = [ordered]@{ updated_at = (Get-Date -Format 'o'); sessions_indexed = $sessCount; pairs = $acc.ToArray() }
    $idx | ConvertTo-Json -Depth 5 | Set-Content (Join-Path $profilesRoot 'cell-config-index.json') -Encoding utf8
}

Write-Host ''
$summary | Write-Host
Write-Host ''
Write-Host "Resultado em: $out" -ForegroundColor Green
