#requires -Version 5.1
<#
.SYNOPSIS
Collect read-only Windows health measurements from one authorized computer.
.DESCRIPTION
Prepared by Nisar Muhammad. Uses an existing WinRM listener and the current
Windows identity. Writes reports on the administrator's computer.
#>
[CmdletBinding()]
param(
    [string]$ComputerName,
    [string]$OutputDirectory = (Join-Path (Get-Location) 'PC Health Reports'),
    [ValidateRange(1,100)][int]$CpuWarningPercent = 85,
    [ValidateRange(1,100)][int]$MemoryWarningPercent = 85,
    [ValidateRange(0,99)][int]$DiskFreeWarningPercent = 15,
    [ValidateRange(1,30)][int]$SampleSeconds = 3,
    [ValidateRange(1,168)][int]$EventHours = 24,
    [ValidateRange(1,100)][int]$MaxEvents = 20,
    [switch]$Csv,
    [switch]$UseSSL
)

function Test-TargetName {
    param([string]$Name)
    if ($Name.Length -gt 253 -or $Name -notmatch '^[A-Za-z0-9](?:[A-Za-z0-9-]{0,61}[A-Za-z0-9])?(?:\.[A-Za-z0-9](?:[A-Za-z0-9-]{0,61}[A-Za-z0-9])?)*$' -or $Name -notmatch '[A-Za-z]') {
        throw 'Enter one Windows hostname or DNS name, such as PC-LAB-025. IP addresses, wildcards and lists are unsupported.'
    }
}

function Test-WinRMPort {
    param([string]$Name, [int]$Port)
    try { $addresses = [Net.Dns]::GetHostAddresses($Name) }
    catch { throw "DNS lookup failed for '$Name'. Confirm the hostname, network/VPN and DNS suffix." }
    $deadline = [DateTime]::UtcNow.AddSeconds(5)
    foreach ($address in $addresses) {
        $remaining = [int]($deadline - [DateTime]::UtcNow).TotalMilliseconds
        if ($remaining -le 0) { break }
        $client = New-Object Net.Sockets.TcpClient $address.AddressFamily
        try {
            $task = $client.ConnectAsync($address, $Port)
            if ($task.Wait($remaining) -and $client.Connected) { return }
        }
        catch { Write-Verbose 'A resolved address did not accept this TCP connection.' }
        finally { $client.Dispose() }
    }
    throw "WinRM TCP port $Port is unreachable on '$Name'. Check power, network/VPN, listener and approved firewall scope. ICMP ping is optional."
}

function Get-SessionFailure {
    param($Failure, [string]$Name)
    if ($Failure.CategoryInfo.Category -in 'PermissionDenied','SecurityError','AuthenticationError' -or
        $Failure.FullyQualifiedErrorId -match 'AccessDenied|LogonFailure' -or
        $Failure.Exception.ErrorCode -in 5,-2147024891,-2147023570) {
        return "Access denied or authentication failed on '$Name'. Check your Windows identity and the endpoint's authorized users."
    }
    return "WinRM session failed on '$Name' after TCP connectivity. Check the listener, PowerShell endpoint, authentication and HTTPS certificate if applicable. $($Failure.Exception.Message)"
}

$script:HealthCollection = {
    param([int]$SampleSeconds, [int]$EventHours, [int]$MaxEvents)
    $ErrorActionPreference = 'Stop'
    $issues = New-Object 'System.Collections.Generic.List[object]'
    function Read-Section ([string]$Name, [scriptblock]$Query) {
        try { & $Query }
        catch { $issues.Add([pscustomobject]@{ Section=$Name; Detail=$_.Exception.Message }) }
    }
    $system = Read-Section 'Computer' { Get-CimInstance Win32_ComputerSystem }
    $os = Read-Section 'Windows and memory' { Get-CimInstance Win32_OperatingSystem }
    $processors = @(Read-Section 'Processor model' { Get-CimInstance Win32_Processor | ForEach-Object Name })
    $drives = @(Read-Section 'Fixed volumes' {
        Get-CimInstance Win32_LogicalDisk -Filter 'DriveType=3' | ForEach-Object {
            [pscustomobject]@{ Drive=$_.DeviceID; Total=$_.Size; Free=$_.FreeSpace }
        }
    })
    $adapters = @(Read-Section 'Network adapters' {
        Get-CimInstance Win32_NetworkAdapterConfiguration -Filter 'IPEnabled=True' | ForEach-Object {
            [pscustomobject]@{ Adapter=$_.Description; Address=$_.IPAddress -join ', '; DNS=$_.DNSServerSearchOrder -join ', '; Gateway=$_.DefaultIPGateway -join ', '; DHCP=$_.DHCPEnabled }
        }
    })
    $windowStart = (Get-Date).AddHours(-$EventHours)
    $events = @(Read-Section 'System events' {
        try {
            Get-WinEvent -FilterHashtable @{LogName='System'; Level=1,2; StartTime=$windowStart} -MaxEvents $MaxEvents |
                ForEach-Object {
                    $message = try { $_.Message } catch { $null }
                    if ($message) { $message = ($message -replace '\s+',' ').Trim(); $message = $message.Substring(0,[Math]::Min(240,$message.Length)) }
                    [pscustomobject]@{ TimeUtc=$_.TimeCreated.ToUniversalTime().ToString('u'); Level=$_.Level; ID=$_.Id; Source=$_.ProviderName; Description=$message }
                }
        }
        catch { if ($_.FullyQualifiedErrorId -notlike 'NoMatchingEventsFound*') { throw } }
    })
    $cpu = @(Read-Section 'CPU counter' {
        for ($sample=0; $sample -lt $SampleSeconds; $sample++) {
            $value = Get-CimInstance Win32_PerfFormattedData_PerfOS_Processor -Filter "Name='_Total'"
            if ($null -ne $value.PercentProcessorTime) { [double]$value.PercentProcessorTime }
            Start-Sleep -Seconds 1
        }
    })
    $processSample = Read-Section 'Process sample' {
        $initial = @{}
        $clock = [Diagnostics.Stopwatch]::StartNew()
        foreach ($p in Get-Process) {
            try { if ($null -ne $p.CPU) { $initial[$p.Id] = @{ Start=$p.StartTime; Cpu=[double]$p.CPU } } }
            catch { continue }
        }
        $first = $clock.Elapsed.TotalSeconds
        Start-Sleep -Seconds $SampleSeconds
        $end = @(Get-Process)
        $elapsed = $clock.Elapsed.TotalSeconds - $first
        $logical = [Environment]::ProcessorCount
        if ($system.NumberOfLogicalProcessors -gt 0) { $logical = $system.NumberOfLogicalProcessors }
        $memoryTop = @($end | Where-Object { $_.WorkingSet64 -gt 0 } | Sort-Object WorkingSet64 -Descending |
            Select-Object -First 5 ProcessName,Id,@{n='WorkingSetMiB';e={[Math]::Round($_.WorkingSet64 / 1MB,1)}})
        $cpuTop = @(foreach ($p in $end) {
            try {
                $start = $initial[$p.Id]
                if ($start -and $null -ne $p.CPU -and $start.Start -eq $p.StartTime -and $p.CPU -ge $start.Cpu) {
                    [pscustomobject]@{ Process=$p.ProcessName; PID=$p.Id; CpuPercent=[Math]::Round([Math]::Min(100,100*($p.CPU-$start.Cpu)/($elapsed*$logical)),2) }
                }
            } catch { continue }
        })
        [pscustomobject]@{ CPU=@($cpuTop | Sort-Object CpuPercent -Descending | Select-Object -First 5); RAM=$memoryTop; Seconds=[Math]::Round($elapsed,2) }
    }
    $boot = $null
    $uptime = $null
    if ($os.LastBootUpTime) {
        $boot = $os.LastBootUpTime.ToUniversalTime().ToString('u')
        $uptime = [Math]::Round(((Get-Date)-$os.LastBootUpTime).TotalHours,1)
    }
    [pscustomobject]@{
        Host=$env:COMPUTERNAME; Manufacturer=$system.Manufacturer; Model=$system.Model
        Windows=$os.Caption; Version=$os.Version; Build=$os.BuildNumber; BootUtc=$boot; UptimeHours=$uptime
        ScanUtc=[DateTime]::UtcNow.ToString('u'); Processors=$processors -join ', '; CpuSamples=$cpu
        TotalKiB=$os.TotalVisibleMemorySize; AvailableKiB=$os.FreePhysicalMemory
        Volumes=$drives; Network=$adapters; Events=$events; Issues=$issues.ToArray()
        TopCpu=@($processSample.CPU | Where-Object { $null -ne $_ })
        TopMemory=@($processSample.RAM | Where-Object { $null -ne $_ })
        ProcessSeconds=$processSample.Seconds
    }
}

function Get-Percent {
    param($Part,$Total)
    if ($null -eq $Part -or $null -eq $Total -or $Total -le 0 -or $Part -lt 0 -or $Part -gt $Total) { return $null }
    return [double]$Part*100/[double]$Total
}
function Get-Mark {
    param($Value,[int]$Threshold,[switch]$Low)
    if ($null -eq $Value) { return 'Unknown' }
    if (($Low -and $Value -le $Threshold) -or (-not $Low -and $Value -ge $Threshold)) { return 'Review' }
    return 'Observed'
}
function Format-Value {
    param($Value,[string]$Unit)
    if ($null -eq $Value -or [string]::IsNullOrWhiteSpace([string]$Value)) { return 'Unknown' }
    if ($Value -is [double]) { return ('{0:0.##}{1}' -f $Value,$Unit) }
    return "$Value$Unit"
}
function Encode-Html {
    param($Value)
    return [Net.WebUtility]::HtmlEncode((Format-Value $Value))
}
function New-Table {
    param([object[]]$Rows,[string[]]$Columns,[string]$Empty='Unknown or unavailable')
    if (-not $Rows.Count) { return "<p class='note'>$(Encode-Html $Empty)</p>" }
    $head = foreach ($key in $Columns) { "<th scope='col'>$(Encode-Html $key)</th>" }
    $body = foreach ($item in $Rows) {
        $cells = foreach ($key in $Columns) {
            $value = $item.$key
            $class = if ($value -eq 'Review') { " class='review'" } elseif ($value -in 'Unknown','Unavailable') { " class='unknown'" } else { '' }
            "<td$class>$(Encode-Html $value)</td>"
        }
        '<tr>'+($cells -join '')+'</tr>'
    }
    '<div class="scroll"><table><thead><tr>'+($head -join '')+'</tr></thead><tbody>'+($body -join '')+'</tbody></table></div>'
}
function Protect-CsvValue {
    param($Value)
    if ($Value -is [string] -and $Value -match '^(?:\s*[=+@-]|[\t\r\n])') { return "'$Value" }
    return $Value
}
function Write-HealthReport {
    param($Data,[string]$Directory,[int]$CpuThreshold,[int]$MemoryThreshold,[int]$DiskThreshold,
          [int]$Hours,[int]$Limit,[switch]$ExportCsv,[switch]$Example)
    $folder = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($Directory)
    [void][IO.Directory]::CreateDirectory($folder)
    $id = ([string]$Data.Host -replace '[^A-Za-z0-9.-]','_').Trim('.')
    $base = "PC-Health-$id-$([DateTime]::UtcNow.ToString('yyyyMMdd-HHmmssfff'))-$([Guid]::NewGuid().ToString('N').Substring(0,8))"
    $path = Join-Path $folder "$base.html"
    $cpu = if (@($Data.CpuSamples).Count -gt 0) { ($Data.CpuSamples | Measure-Object -Average).Average } else { $null }
    $free = Get-Percent $Data.AvailableKiB $Data.TotalKiB
    $used = if ($null -ne $free) { 100-$free } else { $null }
    $cpuMark = Get-Mark $cpu $CpuThreshold
    $ramMark = Get-Mark $used $MemoryThreshold
    $cpuPct = Format-Value $cpu '%'
    $ramPct = Format-Value $used '%'
    $memoryTotal = if ($null -ne $Data.TotalKiB) { Format-Value ([double]$Data.TotalKiB/1MB) ' GiB' } else { 'Unknown' }
    $memoryFree = if ($null -ne $Data.AvailableKiB) { Format-Value ([double]$Data.AvailableKiB/1MB) ' GiB' } else { 'Unknown' }
    $diskRows = @(foreach ($disk in $Data.Volumes) {
        $freePercent = Get-Percent $disk.Free $disk.Total
        $usedPercent = if ($null -ne $freePercent) { 100-$freePercent } else { $null }
        [pscustomobject]@{ Drive=$disk.Drive
            'Capacity GiB'=if ($null -ne $disk.Total) { [Math]::Round($disk.Total/1GB,2) } else { $null }
            'Free GiB'=if ($null -ne $disk.Free) { [Math]::Round($disk.Free/1GB,2) } else { $null }
            'Free %'=Format-Value $freePercent '%'
            'Used %'=Format-Value $usedPercent '%'
            Indicator=Get-Mark $freePercent $DiskThreshold -Low }
    })
    $eventFailure = @($Data.Issues | Where-Object Section -eq 'System events').Count -gt 0
    $eventCount = @($Data.Events | Where-Object { $null -ne $_ }).Count
    $eventText = if ($eventFailure) { "Unavailable or incomplete ($eventCount rows returned)" } else { "$eventCount returned (limit $Limit)" }
    $eventEmpty = if ($eventFailure) { 'System events unavailable. See collection notes.' } else { "No matching critical or error events in the last $Hours hours." }
    $details = @(
        [pscustomobject]@{Item='Manufacturer and model'; Value="$(Format-Value $Data.Manufacturer) / $(Format-Value $Data.Model)"}
        [pscustomobject]@{Item='Windows / version / build'; Value="$(Format-Value $Data.Windows) / $(Format-Value $Data.Version) / $(Format-Value $Data.Build)"}
        [pscustomobject]@{Item='Last boot (UTC)'; Value=$Data.BootUtc}
        [pscustomobject]@{Item='Uptime'; Value=Format-Value $Data.UptimeHours ' hours'}
        [pscustomobject]@{Item='Processor model'; Value=$Data.Processors}
        [pscustomobject]@{Item='Total visible RAM / available RAM'; Value="$memoryTotal / $memoryFree"}
    )
    $observations = @(
        [pscustomobject]@{Metric='CPU average'; Value=$cpuPct; Indicator=$cpuMark; Next='If elevated, repeat under the reported workload and compare the CPU process sample.'}
        [pscustomobject]@{Metric='RAM in use'; Value=$ramPct; Indicator=$ramMark; Next='If elevated, compare working sets and check memory pressure over time.'}
        [pscustomobject]@{Metric='System events'; Value=$eventText; Indicator=if ($eventFailure) {'Unknown'} elseif ($eventCount) {'Review'} else {'Observed'}; Next='Correlate timestamps with the incident and inspect the full event on an approved console.'}
    )
    foreach ($disk in $diskRows) {
        $observations += [pscustomobject]@{Metric="$($disk.Drive) free"; Value=Format-Value $disk.'Free %'; Indicator=$disk.Indicator; Next='If low, review storage usage and follow the approved cleanup process.'}
    }
    $heading = if ($Example) { 'Illustrative sample | Fictional data' } else { 'Read-only snapshot | Treat as sensitive' }
    $html = @"
<!doctype html><html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<meta name="author" content="Nisar Muhammad"><title>PC health report | $(Encode-Html $Data.Host)</title>
<style>
:root{color-scheme:light;font:16px/1.55 system-ui,sans-serif;color:#142d37;background:#edf4f3}body{margin:auto;max-width:1120px;padding:1.5rem}
header{background:#113440;color:#fff;padding:1.5rem 2rem;border-radius:1rem}h1{margin:.2rem 0;font-size:clamp(1.8rem,5vw,3rem)}h2{margin:0 0 .7rem}
section{margin:1.2rem 0;padding:1.25rem;background:#fff;border:1px solid #cfdfdd;border-radius:.7rem}.scroll{overflow-x:auto}
table{width:100%;border-collapse:collapse}th,td{padding:.55rem .7rem;text-align:left;border-bottom:1px solid #dbe8e5;vertical-align:top;overflow-wrap:anywhere}th{background:#e4efed}
section:first-of-type th:nth-child(1){min-width:125px}section:first-of-type th:nth-child(2){min-width:145px}section:first-of-type th:nth-child(3){min-width:110px}
.review{background:#ffe4ce;color:#713318;font-weight:700}.unknown{background:#e7ebf0;color:#354450;font-weight:700}
.note,footer{color:#3d5960}p{margin:.65rem 0}
</style></head><body>
<header><p>$heading</p><h1>PC health report</h1><p>$(Encode-Html $Data.Host) | Scan finished $(Encode-Html $Data.ScanUtc)</p></header>
<section><h2>Observed measurements and next checks</h2>
<p>CPU review at $CpuThreshold% or higher, RAM at $MemoryThreshold% or higher, and disk free at $DiskThreshold% or lower. Indicators apply to individual measurements.</p>
$(New-Table $observations @('Metric','Value','Indicator','Next'))
<p>CPU value averages $(@($Data.CpuSamples).Count) Windows total-CPU readings taken about one second apart. Measurements and event timestamps are leads for investigation.</p></section>
<section><h2>Computer and Windows</h2>$(New-Table $details @('Item','Value'))</section>
<section><h2>Fixed volumes</h2>$(New-Table $diskRows @('Drive','Capacity GiB','Free GiB','Free %','Used %','Indicator'))</section>
<section><h2>Top CPU processes</h2><p>CPU-time delta over $(Encode-Html $Data.ProcessSeconds) seconds, divided by logical processor count and elapsed time. Processes that exited, restarted or could not be read may be absent.</p>$(New-Table $Data.TopCpu @('Process','PID','CpuPercent'))</section>
<section><h2>Top memory processes</h2><p>Working set is resident memory and can include shared pages.</p>$(New-Table $Data.TopMemory @('ProcessName','Id','WorkingSetMiB'))</section>
<section><h2>IP-enabled adapters</h2>$(New-Table $Data.Network @('Adapter','Address','DNS','Gateway','DHCP'))</section>
<section><h2>System critical and error events</h2><p>Last $Hours hours, up to $Limit newest matching events. Level 1 is critical and level 2 is error. Descriptions may contain internal details.</p>$(New-Table $Data.Events @('TimeUtc','Level','ID','Source','Description') $eventEmpty)</section>
<section><h2>Collection notes</h2>$(New-Table $Data.Issues @('Section','Detail') 'No section errors were reported. Unavailable individual values can still appear as Unknown.')</section>
<footer>Prepared by Nisar Muhammad | Store and share reports through approved channels.</footer></body></html>
"@
    $html | Set-Content -LiteralPath $path -Encoding UTF8 -ErrorAction Stop
    $csvPath = if ($ExportCsv) {
        $target = Join-Path $folder "$base.csv"
        $observations | ForEach-Object {
            [pscustomobject]@{ Computer=Protect-CsvValue $Data.Host; ScanUtc=Protect-CsvValue $Data.ScanUtc
                Metric=Protect-CsvValue $_.Metric; Value=Protect-CsvValue $_.Value
                Indicator=$_.Indicator; Next=$_.Next }
        } | Export-Csv -LiteralPath $target -NoTypeInformation -Encoding UTF8 -ErrorAction Stop
        $target
    } else { $null }
    [pscustomobject]@{ Html=$path; Csv=$csvPath; SectionErrors=@($Data.Issues).Count }
}

if ($MyInvocation.InvocationName -ne '.') {
    Test-TargetName $ComputerName
    $port = if ($UseSSL) { 5986 } else { 5985 }
    Test-WinRMPort $ComputerName $port
    $session = $null
    try {
        try {
            $session = New-PSSession -ComputerName $ComputerName -UseSSL:$UseSSL -Port $port -Authentication Kerberos `
                -ConfigurationName Microsoft.PowerShell -SessionOption (New-PSSessionOption -OpenTimeout 10000) -ErrorAction Stop
        } catch { throw (Get-SessionFailure $_ $ComputerName) }
        try {
            $data = Invoke-Command -Session $session -ScriptBlock $script:HealthCollection `
                -ArgumentList $SampleSeconds,$EventHours,$MaxEvents -ErrorAction Stop
        } catch { throw "Remote collection did not complete for '$ComputerName'. $($_.Exception.Message)" }
        if ($null -eq $data -or @($data).Count -ne 1) { throw 'The remote endpoint did not return one diagnostic result.' }
    } finally {
        if ($session) { Remove-PSSession -Session $session -ErrorAction SilentlyContinue }
    }
    try {
        Write-HealthReport $data $OutputDirectory $CpuWarningPercent $MemoryWarningPercent $DiskFreeWarningPercent `
            $EventHours $MaxEvents -ExportCsv:$Csv
    } catch { throw "Report write failed. Check the local output folder and permissions. $($_.Exception.Message)" }
}
