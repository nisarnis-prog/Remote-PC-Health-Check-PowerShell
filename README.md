# Remote PC Health Check for PowerShell

Prepared by Nisar Muhammad

Read-only Windows diagnostics for one authorized computer, with a local HTML report and optional CSV summary.

**[Download the illustrated beginner guide](Documentation/Remote_PC_Health_Check_Beginners_Guide.pdf?raw=true)** · **[Preview the guide](Documentation/Remote_PC_Health_Check_Beginners_Guide.pdf)** · **[Get the script](Get-PCHealth.ps1?raw=true)**

## Before you start

Use **Windows PowerShell 5.1** on a supported, domain-joined Windows administrator computer. The supported design targets a serviced Windows 11 or Windows Server installation with the Windows PowerShell 5.1 endpoint `Microsoft.PowerShell`, a working WinRM listener, and an identity authorized for that endpoint and the requested data. Use a hostname or FQDN and a domain or trusted-domain identity that can authenticate with Kerberos. Workgroups, IP literals, alternate credentials, custom listeners and JEA configurations are outside this workflow.

An approved firewall policy must allow the administrator computer to reach TCP **5985** for WinRM HTTP or **5986** for WinRM HTTPS. The HTTPS switch requires an existing trusted certificate matching the name. Kerberos authenticates and encrypts WSMan messages by default. See [Microsoft's remote requirements](https://learn.microsoft.com/powershell/module/microsoft.powershell.core/about/about_remote_requirements?view=powershell-5.1) and [remoting security](https://learn.microsoft.com/powershell/scripting/security/remoting/winrm-security).

## Quick start

1. Use **Code → Download ZIP**, extract it, and open Windows PowerShell in the extracted folder.
2. Inspect the script and compare its SHA-256 with an independently trusted value if your organization provides one. Use your organization's approved execution policy and script trust process.
3. Confirm the assigned target name from the ticket, asset inventory, or the target's `hostname`. Use only a computer you are authorized to assess.

```powershell
Get-FileHash -Algorithm SHA256 -LiteralPath .\Get-PCHealth.ps1
Resolve-DnsName PC-LAB-025
Test-WSMan -ComputerName PC-LAB-025 -Authentication Kerberos
.\Get-PCHealth.ps1 -ComputerName PC-LAB-025
```

```powershell
.\Get-PCHealth.ps1 -ComputerName PC-LAB-025 -OutputDirectory ".\Helpdesk Reports" -Csv
.\Get-PCHealth.ps1 -ComputerName PC-LAB-025 -UseSSL -SampleSeconds 5
```

The script returns the HTML path, the optional CSV path, and the count of sections that reported errors. Open the HTML locally in a browser. The default folder is `PC Health Reports` under the current directory. Report filenames include the hostname, UTC time and a short unique suffix.

| Parameter | Default | Purpose |
| --- | --- | --- |
| `ComputerName` | Required | One hostname or FQDN |
| `OutputDirectory` | `PC Health Reports` | Local destination |
| `CpuWarningPercent` | 85 | Review average CPU at or above this value |
| `MemoryWarningPercent` | 85 | Review used RAM at or above this value |
| `DiskFreeWarningPercent` | 15 | Review fixed volume free space at or below this value |
| `SampleSeconds` | 3 | Number of total CPU readings and nominal process sample interval, 1–30 |
| `EventHours` / `MaxEvents` | 24 / 20 | Lookback and cap for System critical and error events |
| `Csv` | Off | Export summary observations as CSV |
| `UseSSL` | Off | Use an existing WinRM HTTPS listener on 5986 |

## What the report shows

- Host identity, Windows build, boot time, uptime and processor model
- Mean total CPU from approximately one-second-spaced Windows readings, plus top processes ranked by CPU-time delta across a measured interval
- Visible RAM, available RAM and working set by process
- Fixed-drive capacity and free/used percentages
- IP-enabled adapters, addresses, gateway, DNS and DHCP
- Recent System errors and critical events with short descriptions

**Observed** marks a measurement without a configured warning. **Review** identifies a threshold or event worth investigating. **Unknown** covers unavailable values. The report makes no overall health verdict. A short snapshot and nearby events can guide follow-up and cannot establish root cause.

[Sample HTML report](Examples/Sample_Report.html) · [Sample CSV](Examples/Sample_Output.csv). Fictional illustration only. The live script reads the target's actual measurements.

## Troubleshooting

| Result | Check |
| --- | --- |
| DNS lookup failed | Confirm the asset's name or FQDN, DNS suffix and VPN connection. |
| TCP listener unreachable | Check power, routing, approved firewall scope and WinRM listener. A failed ping alone does not establish this. |
| WinRM session failed | Check the listener transport, endpoint, Kerberos, and certificate for HTTPS. A listening port does not prove authorization. |
| Access denied | Ask the endpoint owner to verify your current Windows identity, delegated rights and the data sources the account can read. |
| Empty events | The report distinguishes no matches in the window from a log that could not be read. |
| Partial report | Read Collection notes and check affected providers or permissions with the endpoint owner. |
| Report write failed | Check the local path and folder permissions or choose another approved destination. |

## Security and scope

The script reads diagnostic information from the target and writes only to the local report folder. Use it under your organization's authorization and data-handling rules. Reports can expose hostnames, addresses, process names, and event text. Review before sharing and store them in an approved location. The report does not assess third-party antivirus or complete Windows Update compliance and has no automatic repair capability.

## Validation

Run `powershell.exe -NoProfile -File .\Tests\Invoke-Validation.ps1` from the repository root using your approved execution policy. See [QA results](Tests/QA.md) for local and simulated checks. A live authorized remote Windows target was unavailable for release validation.

## License

[MIT](LICENSE). Provided as-is for authorized diagnostic use. Verify findings before changing any managed system.
