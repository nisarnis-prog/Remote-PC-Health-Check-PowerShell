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
3. Confirm the assigned target name from the ticket or asset inventory, or look it up on the target as shown below. Use only a computer you are authorized to assess.

### Find the computer name

1. On the **target Windows computer**, press **Windows + R**.
2. Type `cmd` and press **Enter**.
3. Type `hostname`.
4. Press **Enter**.
5. Copy the displayed computer name.
6. Use that name in the three PowerShell commands below on the **administrator's computer**.

Run the commands in Windows PowerShell on the **administrator's computer**, from the folder containing `Get-PCHealth.ps1`.

> [!IMPORTANT]
> **PC-LAB-025 is fictional.** Replace it with the actual target computer name in **all three** commands below. The `Get-FileHash` command checks the local script file and stays exactly as shown.

| Replace the name in | Example command |
| --- | --- |
| DNS lookup | `Resolve-DnsName PC-LAB-025` |
| WinRM check | `Test-WSMan -ComputerName PC-LAB-025 -Authentication Kerberos` |
| Health check | `.\Get-PCHealth.ps1 -ComputerName PC-LAB-025` |

### Worked example

If the target's `hostname` command displays `OFFICE-PC01`, enter the following on the administrator's computer:

```powershell
Get-FileHash -Algorithm SHA256 -LiteralPath .\Get-PCHealth.ps1

Resolve-DnsName OFFICE-PC01

Test-WSMan -ComputerName OFFICE-PC01 -Authentication Kerberos

.\Get-PCHealth.ps1 -ComputerName OFFICE-PC01
```

```powershell
.\Get-PCHealth.ps1 -ComputerName OFFICE-PC01 -OutputDirectory ".\Helpdesk Reports" -Csv
.\Get-PCHealth.ps1 -ComputerName OFFICE-PC01 -UseSSL -SampleSeconds 5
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

## Safety, User Responsibilities and Liability

### Authorized Use

This project is intended for legitimate IT administration, troubleshooting, educational purposes, and authorized system diagnostics only.

Users must obtain appropriate permission before running the script against any computer, server, network, or organizational environment.

Do not use this tool to access or collect information from systems you do not own or are not authorized to administer.

### User Responsibilities

Users are responsible for:

- Reviewing and understanding the PowerShell script before execution.
- Testing the script in a controlled environment before production use.
- Ensuring that required permissions and remote-management configurations are approved by their organization.
- Following applicable IT security policies, privacy requirements, and local laws.
- Protecting generated reports that may contain computer names, IP addresses, process information, and system event details.
- Verifying diagnostic findings before taking any corrective action.
- Maintaining appropriate backups and recovery procedures where relevant.

### No Warranty

This project is provided "AS IS", without warranties of any kind, express or implied, including warranties of merchantability, fitness for a particular purpose, or non-infringement, to the extent permitted by applicable law.

The script is intended to collect diagnostic information. It does not guarantee accurate identification of every performance issue, security problem, or system fault.

### Limitation of Liability

To the maximum extent permitted by applicable law, the author and contributors shall not be liable for any direct, indirect, incidental, consequential, special, or other damages arising from the use, misuse, inability to use, or reliance on this project.

This includes, without limitation, system disruption, data loss, service interruption, security incidents, or business losses.

Nothing in this section excludes liability that cannot legally be excluded.

### Independent Verification

Users should independently verify the script's suitability, compatibility, security implications, and results before using it in production environments.

The author does not provide a guarantee of technical support, maintenance, or compatibility with every Windows configuration.

This section supplements the repository's MIT License and does not replace or modify it.

## License

[MIT](LICENSE). Provided as-is for authorized diagnostic use. Verify findings before changing any managed system.
