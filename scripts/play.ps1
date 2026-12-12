<#
.SYNOPSIS
  Abre o launcher de dev com uma build do catálogo e sem medição: para jogar e avaliar a experiência.

.DESCRIPTION
  Não grava relatório, não amostra o sistema e não liga nenhum diagnóstico do jogo.
  O log fica só com erros (VODKA_QUIET=1) e o registro de travadas fica desligado (LARP_HITCH_MS=0).
  Para medir, use profile-run.ps1.
#>
param(
    [ValidateSet('main', 'gpt', 'gemini', 'claude')][string]$Variant = 'main',
    [string]$DevDir = 'V:\vodka-dev',
    [string]$ExeId = 'vodka-dev'
)

$ErrorActionPreference = 'Stop'
if (Get-Process vodka-launcher, vodka -ErrorAction SilentlyContinue) { throw 'Feche o VODKA (launcher e jogo) antes.' }

$runDir = Join-Path $DevDir 'builds\run'
$launcher = Join-Path $runDir 'vodka-launcher.exe'
$binary = Join-Path $DevDir "builds\$Variant\vodka.exe"
$core = Join-Path $runDir 'vodka.exe'
$hash = (Get-FileHash -LiteralPath $binary).Hash
$catalog = Get-Content (Join-Path $DevDir 'builds\catalog.json') -Raw | ConvertFrom-Json
$selected = @($catalog | Where-Object { $_.variant -eq $Variant })
if ($selected.Count -ne 1 -or $selected[0].sha256 -ne $hash) { throw "A build $Variant diverge do catálogo em $DevDir\builds." }
if (!(Test-Path $core) -or (Get-FileHash -LiteralPath $core).Hash -ne $hash) { Copy-Item -LiteralPath $binary -Destination $core -Force }

# O launcher repassa ao jogo as variáveis LARP_* que não gerencia.
foreach ($name in 'LARP_CARD_TIMES', 'LARP_STALL_S', 'LARP_PERF_OVERLAY', 'LARP_LOG') { Remove-Item "Env:$name" -ErrorAction SilentlyContinue }
$env:VODKA_QUIET = '1'
$env:LARP_HITCH_MS = '0'
$env:LARP_PIPELINE_EXE_ID = $ExeId

Write-Host "Build $Variant · SHA-256 $hash · sem medição. Dê Play e jogue; feche o jogo e o launcher ao terminar." -ForegroundColor Cyan
Start-Process $launcher -WorkingDirectory $runDir -Wait
