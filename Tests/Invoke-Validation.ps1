#requires -Version 5.1
[CmdletBinding()]
param([switch]$WriteExamples)
$ErrorActionPreference='Stop'
$root=Split-Path -Parent $PSScriptRoot
$tool=Join-Path $root 'Get-PCHealth.ps1'
. $tool

function Assert-True ($Condition,[string]$Label) {
    if (-not $Condition) { throw "FAIL $Label" }
    Write-Host "PASS $Label"
}
function Assert-Throws ([scriptblock]$Action,[string]$Pattern,[string]$Label) {
    try { & $Action; throw 'Expected failure was absent' }
    catch { Assert-True ($_.Exception.Message -match $Pattern) $Label }
}
$tokens=$null
$errors=$null
[void][System.Management.Automation.Language.Parser]::ParseFile($tool,[ref]$tokens,[ref]$errors)
Assert-True ($errors.Count -eq 0) 'Windows PowerShell syntax'
Assert-Throws { & $tool -ComputerName 'bad host;*' } 'one Windows hostname' 'Invalid hostname at entry point'
Assert-Throws { Test-WinRMPort 'localhost' 1 } 'TCP port 1 is unreachable' 'Unreachable TCP listener via loopback'
$failure=[System.Management.Automation.ErrorRecord]::new(
    [UnauthorizedAccessException]::new('Denied'), 'TestAccessDenied',
    [System.Management.Automation.ErrorCategory]::PermissionDenied, 'PC-LAB-025')
Assert-True ((Get-SessionFailure $failure 'PC-LAB-025') -match 'Access denied') 'Access-denied error mapping (simulated)'
Assert-True ((Get-Percent 4 100) -eq 4) 'Percentage calculation'
Assert-True ($null -eq (Get-Percent $null 100)) 'Unknown percentage'
Assert-True ($null -eq (Get-Percent 6 5)) 'Invalid numerator is unknown'
Assert-True ((Get-Mark 85 85) -eq 'Review') 'High threshold inclusive'
Assert-True ((Get-Mark 15 15 -Low) -eq 'Review') 'Low threshold inclusive'
Assert-True ((Get-Mark 84 85) -eq 'Observed') 'Below high threshold'
Assert-True ((Get-Mark $null 85) -eq 'Unknown') 'Missing measurement'
Assert-True ((Protect-CsvValue '=SUM(1,2)') -eq "'=SUM(1,2)") 'CSV formula protection'

# Run the actual collector locally with bounded fixtures for denied/unavailable sources.
function Get-CimInstance {
    param($ClassName,$Filter)
    if ($ClassName -eq 'Win32_ComputerSystem') { return [pscustomobject]@{Model='Demo'; Manufacturer='Example'; NumberOfLogicalProcessors=4} }
    if ($ClassName -eq 'Win32_LogicalDisk') { return [pscustomobject]@{DeviceID='C:';Size=100GB;FreeSpace=4GB} }
    throw 'Fixture source unavailable'
}
function Get-WinEvent { throw [UnauthorizedAccessException]::new('Fixture denied') }
function Get-Process { @() }
function Start-Sleep {}
$partial=& $script:HealthCollection 1 24 20
Assert-True (@($partial.Issues).Count -ge 4 -and @($partial.Volumes).Count -eq 1) 'Collector isolates failures and keeps successful sections'
Assert-True (@($partial.CpuSamples).Count -eq 0 -and $null -eq $partial.AvailableKiB) 'Failed counters and RAM stay unknown'

$example=[pscustomobject]@{
    Host='PC-LAB-025'; Manufacturer='Example Systems'; Model='Lab Desktop'
    Windows='Windows 11 Pro'; Version='10.0'; Build='26100'; BootUtc='2026-10-10 04:30:00Z'
    UptimeHours=54.2; ScanUtc='2026-10-12 10:42:00Z'; Processors='Example 8-core CPU'
    CpuSamples=@(22,25,25); TotalKiB=16777216; AvailableKiB=1342177
    Volumes=@([pscustomobject]@{Drive='C:';Total=250GB;Free=10GB})
    Network=@([pscustomobject]@{Adapter='Example Ethernet';Address='192.0.2.25';DNS='192.0.2.53';Gateway='192.0.2.1';DHCP=$true})
    TopCpu=@([pscustomobject]@{Process='Teams';PID=3140;CpuPercent=14})
    TopMemory=@([pscustomobject]@{ProcessName='msedge';Id=4820;WorkingSetMiB=1843})
    ProcessSeconds=3.01; Issues=@()
    Events=@(
        [pscustomobject]@{TimeUtc='2026-10-12 10:32:00Z';Level=2;ID=7031;Source='Service Control Manager';Description='Illustration: a service ended unexpectedly.'}
        [pscustomobject]@{TimeUtc='2026-10-12 10:21:00Z';Level=2;ID=10010;Source='DistributedCOM';Description='Illustration: a component did not register before the timeout.'}
        [pscustomobject]@{TimeUtc='2026-10-12 09:59:00Z';Level=2;ID=7000;Source='Service Control Manager';Description='Illustration: a service failed to start.'}
    )
}
$tmp=Join-Path ([IO.Path]::GetTempPath()) ("PC Health Validation "+[Guid]::NewGuid().ToString('N'))
try {
    $out=Write-HealthReport $example $tmp 85 85 15 24 20 -ExportCsv -Example
    $body=Get-Content -Raw -LiteralPath $out.Html
    Assert-True ((Test-Path -LiteralPath $out.Html) -and (Test-Path -LiteralPath $out.Csv)) 'HTML and CSV write into a directory with spaces'
    Assert-True ($body -match 'Fictional data' -and $body -match '92%' -and $body -match '>4%<' -and $body -match '3 returned') 'Illustrative report values and labeling'
    Assert-True (@(Import-Csv -LiteralPath $out.Csv).Count -eq 4) 'CSV observations round trip'
    if ($WriteExamples) {
        $examples=Join-Path $root 'Examples'
        [void][IO.Directory]::CreateDirectory($examples)
        Copy-Item -LiteralPath $out.Html -Destination (Join-Path $examples 'Sample_Report.html') -Force
        Copy-Item -LiteralPath $out.Csv -Destination (Join-Path $examples 'Sample_Output.csv') -Force
    }
    $partial.Host='<script>alert(1)</script>'
    $partial.Issues+= [pscustomobject]@{Section='Test';Detail='<b>escaped & safe</b>'}
    $other=Write-HealthReport $partial $tmp 85 85 15 24 20
    $body=Get-Content -Raw -LiteralPath $other.Html
    Assert-True ($body -match '&lt;script&gt;' -and $body -notmatch '<script>' -and $body -match '&amp; safe') 'Untrusted fields HTML-escaped'
    Assert-True ($body -match 'System events unavailable' -and $body -match 'Unknown' -and $body -match 'C: free') 'Partial report distinguishes unavailable events'
    $empty=$example.PSObject.Copy()
    $empty.Events=@()
    $none=Write-HealthReport $empty $tmp 85 85 15 24 20
    Assert-True ((Get-Content -Raw -LiteralPath $none.Html) -match 'No matching critical or error events') 'Empty event query distinguished from access denied'
} finally {
    if (Test-Path -LiteralPath $tmp) {
        Get-ChildItem -LiteralPath $tmp -File | Remove-Item
        Remove-Item -LiteralPath $tmp
    }
}
