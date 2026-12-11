<#
.SYNOPSIS
  Amostra CPU, RAM, disco e GPU do vodka.exe até ele fechar. Chamado pelo profile-run.ps1.

.DESCRIPTION
  Grava em -Out:
    system.csv   a cada -Interval s: CPU do processo e do núcleo mais ocupado, RAM do processo e do
                 sistema, commit, hard faults, disco, GPU (uso, VRAM, clock, energia, temperatura)
    threads.csv  os threads mais ocupados de cada amostra, pelo nome que o VODKA dá a eles
  Usa classes CIM e não Get-Counter, porque os nomes dos contadores mudam com o idioma do Windows.
#>
param(
    [Parameter(Mandatory)][string]$Out,
    [int]$Interval = 5,
    [int]$TopThreads = 8
)

[Threading.Thread]::CurrentThread.CurrentCulture = [Globalization.CultureInfo]::InvariantCulture
New-Item -ItemType Directory -Force $Out | Out-Null

Add-Type -Namespace Native -Name Thread -MemberDefinition @'
[DllImport("kernel32.dll")] public static extern System.IntPtr OpenThread(uint access, bool inherit, uint id);
[DllImport("kernel32.dll")] public static extern int GetThreadDescription(System.IntPtr thread, out System.IntPtr text);
[DllImport("kernel32.dll")] public static extern bool CloseHandle(System.IntPtr handle);
[DllImport("kernel32.dll")] public static extern System.IntPtr LocalFree(System.IntPtr mem);
'@

$names = @{}
function Get-ThreadName([int]$id) {
    if ($names.ContainsKey($id)) { return $names[$id] }
    $name = ''
    $h = [Native.Thread]::OpenThread(0x0800, $false, [uint32]$id)
    if ($h -ne [IntPtr]::Zero) {
        $text = [IntPtr]::Zero
        if ([Native.Thread]::GetThreadDescription($h, [ref]$text) -ge 0 -and $text -ne [IntPtr]::Zero) {
            $name = [Runtime.InteropServices.Marshal]::PtrToStringUni($text)
            [void][Native.Thread]::LocalFree($text)
        }
        [void][Native.Thread]::CloseHandle($h)
    }
    if (-not $name) { $name = "tid-$id" }
    $names[$id] = $name
    $name
}

$system = Join-Path $Out 'system.csv'
$threads = Join-Path $Out 'threads.csv'
'time,proc_cpu_pct,max_core_pct,ws_gb,private_gb,sys_avail_gb,commit_gb,commit_limit_gb,hard_faults_s,disk_busy_pct,disk_queue,proc_read_mb_s,proc_write_mb_s,gpu_util,vram_mb,gpu_clock_mhz,gpu_power_w,gpu_temp_c' | Set-Content $system
'time,tid,name,pct_of_core' | Set-Content $threads

$cores = [Environment]::ProcessorCount
$prevT = $null; $prevCpu = 0; $prevThreads = @{}
$seen = $false
while ($true) {
    $p = Get-Process vodka -ErrorAction SilentlyContinue | Select-Object -First 1
    if (-not $p) { if ($seen) { break }; Start-Sleep 2; continue }
    $seen = $true
    $now = Get-Date
    $stamp = $now.ToString('HH:mm:ss')

    $cpu = $p.TotalProcessorTime.TotalSeconds
    $cur = @{}
    foreach ($t in $p.Threads) { try { $cur[$t.Id] = $t.TotalProcessorTime.TotalSeconds } catch {} }

    $mem = Get-CimInstance Win32_PerfFormattedData_PerfOS_Memory
    $disk = Get-CimInstance Win32_PerfFormattedData_PerfDisk_PhysicalDisk -Filter "Name='_Total'"
    $io = Get-CimInstance Win32_PerfFormattedData_PerfProc_Process -Filter "Name='vodka'" -ErrorAction SilentlyContinue | Select-Object -First 1
    $coresNow = Get-CimInstance Win32_PerfFormattedData_Counters_ProcessorInformation | Where-Object { $_.Name -notmatch '_Total' }
    $maxCore = ($coresNow.PercentProcessorTime | Measure-Object -Maximum).Maximum
    $gpu = (& nvidia-smi --query-gpu=utilization.gpu,memory.used,clocks.gr,power.draw,temperature.gpu --format=csv,noheader,nounits 2>$null) -replace ' ', ''
    if (-not $gpu) { $gpu = ',,,,' }

    if ($prevT) {
        $dt = ($now - $prevT).TotalSeconds
        $procPct = [math]::Round(100 * ($cpu - $prevCpu) / $dt / $cores, 1)
        $row = @(
            $stamp, $procPct, $maxCore,
            [math]::Round($p.WorkingSet64 / 1GB, 2), [math]::Round($p.PrivateMemorySize64 / 1GB, 2),
            [math]::Round($mem.AvailableMBytes / 1024, 2),
            [math]::Round($mem.CommittedBytes / 1GB, 2), [math]::Round($mem.CommitLimit / 1GB, 2),
            $mem.PagesInputPersec,
            $disk.PercentDiskTime, $disk.CurrentDiskQueueLength,
            $(if ($io) { [math]::Round($io.IOReadBytesPersec / 1MB, 1) } else { '' }),
            $(if ($io) { [math]::Round($io.IOWriteBytesPersec / 1MB, 1) } else { '' }),
            $gpu
        ) -join ','
        Add-Content $system $row

        $busy = foreach ($id in $cur.Keys) {
            if ($prevThreads.ContainsKey($id)) {
                [pscustomobject]@{ id = $id; pct = 100 * ($cur[$id] - $prevThreads[$id]) / $dt }
            }
        }
        $busy | Sort-Object pct -Descending | Select-Object -First $TopThreads | Where-Object { $_.pct -ge 1 } | ForEach-Object {
            '{0},{1},"{2}",{3}' -f $stamp, $_.id, (Get-ThreadName $_.id), [math]::Round($_.pct, 1)
        } | Add-Content $threads
    }
    $prevT = $now; $prevCpu = $cpu; $prevThreads = $cur
    Start-Sleep $Interval
}
