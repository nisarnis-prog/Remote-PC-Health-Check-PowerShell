# Release validation

Prepared by Nisar Muhammad

The Windows PowerShell 5.1 validation script passed 20 checks. Run it from the repository root with the approved execution policy.

| Area | Result |
| --- | --- |
| PowerShell syntax and invalid hostname | Parser and actual entry point passed |
| Unreachable WinRM port | Passed against a closed loopback TCP port |
| Access-denied classification | Passed with a simulated Windows PowerShell error record |
| CPU, RAM and disk threshold rules | Percentage, boundary, invalid-input and unknown cases passed |
| Partial collection | Simulated missing providers and denied events. The successful fixed-volume section was retained |
| HTML and CSV | Fixture output generated under a path with spaces. HTML escaping, CSV formula protection and CSV round trip passed |
| Events | Empty query and unavailable section rendered as distinct states |
| Guide | All eight PDF pages rendered and inspected |

No authorized domain-joined remote endpoint was available for live testing. Kerberos and HTTPS session establishment and the end-to-end collection against a real remote computer remain unverified. The published examples use only fictional data.
