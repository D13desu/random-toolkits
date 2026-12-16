# Active Directory Replication Health

Windows Toolkit 0.35.0: **Network → Active Directory and time → Replication Health (forest diagnostics and report)**. The existing targeted AD checks remain available. No remediation commands are exposed and nothing is installed automatically.

## Menu

1. Quick replication health check — Repadmin summary and structured forest failures/partner metadata.
2. Detailed replication diagnostics — all hosted partition partner metadata, `repadmin /showrepl *`, `/showrepl * /csv`, and DCDiag Replications.
3. Replication queues and topology — Repadmin queue/connection output, structured connection/site-link inventory and pending operations.
4. DNS health check — read-only DCDiag DNS/Advertising and DC hostname/AD SRV queries.
5. Time synchronisation check — local monitor/status/source, plus PDC Emulator source/status/configuration.
6. RPC connectivity diagnostics — choose a source DC and a different destination DC.
7. Full replication health report — combines all sections and Directory Service events.
8. Return to previous menu — also available through normal B/Esc/Backspace/Q controls.

All report screens use the shared searchable arrow menu. Select a row for its complete evidence, **D** for dependencies/inventory/coverage, or **E** to export. Reports are timestamped, collected once and retained in memory until leaving the screen; rerun a menu option to refresh.

## Requirements and execution context

Run from a domain controller or domain-joined administrative workstation, using Windows PowerShell 5.0+ (5.1 or 7 recommended). Different checks require different rights; errors remain UNKNOWN rather than requiring elevation for the entire menu.

- Active Directory PowerShell/RSAT: structured forest/domain/DC/FSMO discovery, replication failures, partner metadata, queues, connections and site links. Installed RSAT compatibility determines whether PowerShell 7 imports it directly or through Windows PowerShell compatibility.
- Repadmin and DCDiag: RSAT AD DS native tools, checked independently of the PowerShell module. Missing tools do not block other report sections.
- `Resolve-DnsName`, `Test-NetConnection`, W32Time and remote event-log permissions: required for their corresponding evidence.
- Source-DC PowerShell remoting/current-account permissions: required for DC-to-DC tests when the collector is not the selected source. WinRM/firewalls/services are never enabled or altered. No credentials are requested or stored.
- PortQry is optional and checked **on the actual selected source DC**. If available, `portqry.exe -n <destination> -e 135 -p TCP` is captured. Built-in native endpoint enumeration is reused even when PortQry is absent; PortQry's localized text is not parsed to infer service health.

Collector identity and selected source/destination are recorded separately. The source worker verifies its own CIM hostname, primary DNS suffix (including disjoint DNS namespaces), AD membership and DC role against the selected FQDN **before any connectivity tests**. If remoting, identity or permissions fail, the DC-to-DC result is UNKNOWN. A workstation test is never silently labelled DC-to-DC.

The module uses the existing JSON/CSV exporter and shared status colours. It adds no persistent transcript or separate logging system; timestamped result/error/native-output records are the diagnostic log.

## Replication, DNS and time evidence

Structured queries include `Get-ADReplicationFailure -Target <discovered-forest-FQDN> -Scope Forest` and `Get-ADReplicationPartnerMetadata -Target <discovered-forest-FQDN> -Scope Forest -Partition *`. The explicit forest target follows Microsoft's documented forest-scoping examples instead of relying on `-Target *`; `-Partition *` is documented for all hosted partitions. Failure counts/error codes, last attempts/successes, partition, server and partner are retained. The 24-hour last-success threshold is a **review warning**, not proof of failure: account for replication schedules and intentionally offline controllers.

Native commands preserve stdout, stderr, arguments, execution machine, timeout and exit code. Repadmin uses `/replsummary`, `/showrepl *`, `/showrepl * /csv`, `/queue *`, `/showconn *`. DCDiag uses `/test:Replications /e /v` and `/test:Advertising /e`.

**Deliberate DNS safety adjustment:** Microsoft's documentation states that `dcdiag /test:DNS` defaults to `/DnsAll`, which includes dynamic-update testing. To satisfy diagnostic-only operation, this module uses **`dcdiag /test:DNS /e /v /DnsRecordRegistration`** instead. This includes basic DNS tests and checks registered A/CNAME/SRV records; `/DnsAll`, `/DnsDynamicUpdate`, `/fix` and repair/replication switches are excluded by an explicit allowlist.

Structured DNS queries cover discovered DC hostnames and domain LDAP/DC, Kerberos, PDC and forest GC SRV records. These run through the **collector's** resolver configuration, not each DC's DNS client. Successful responses do not prove DNS-zone replication or authoritative equivalence. Failed/negative queries preserve errors and are UNKNOWN when the cause cannot be established.

W32Time runs `/monitor`, `/query /status`, `/query /source` on the collector. Each discovered domain PDC (first eight) is explicitly targeted with `/query /computer:<PDC> /source`, `/status`, `/configuration`. Configured versus active source, offset and synchronization quality require review of localized raw output; command success is not a synchronization PASS.

## RPC: mapper, DRS transport and application health

From the verified source DC, `Test-NetConnection` tests destination TCP 135. The existing RPC native helper enumerates the endpoint mapper at the numeric IP returned by that handshake. It identifies the DRS interface UUID **`e3514235-4b06-11d1-ab04-00c04fc2dcd2`**, selects only valid advertised `ncacn_ip_tcp` endpoints and tests up to eight distinct ports using `Test-NetConnection` on the same source. Probes stay pinned to the original numeric destination, ignoring any host advertised in a binding.

No dynamic-range scan is performed. A failed completed handshake is FAIL; timeout/permission/worker failure is UNKNOWN. Port 135 alone never establishes DRS reachability. Even successful mapper **and advertised DRS TCP handshakes** leave authenticated RPC bind, authorization and replication operations UNKNOWN: the module does not invoke DRS operations or force replication. Structured replication metadata supplies separate observed replication outcomes.

One explicitly selected **directed pair** is covered per run. This does not certify forest-wide paths or the reverse direction. Enumerations can be partial; an absent DRS endpoint in a capped/error result is not proof that the service is absent. A statically configured DRS port is handled through its advertised endpoint without changing NTDS settings.

## Status, bounds and exports

- **PASS:** the named, scoped observation succeeded (for native rows, command execution only).
- **WARNING:** stale successful replication, observed event warnings/errors, nonzero native exit, or topology needing review. Scope/coverage is still visible.
- **FAIL:** observed structured replication failure/nonzero partner result, or a completed negative source-DC TCP test.
- **UNKNOWN:** missing tools, denied permissions, incomplete/empty ambiguous data, unverified RPC application health or raw-only time assessment.

Overall health prioritizes FAIL, then WARNING, then UNKNOWN, then PASS across health-evidence rows. Native exit-code success is excluded from that calculation. No observation erases unknown coverage. Full reports normally retain UNKNOWN assessments requiring review; they are not a forest health certificate.

Bounds: 32 domains / 64 DCs in the inventory; 5,000 failure/partner rows plus a sentinel; 1,001 connection/site-link rows and 201 queue operations per DC (hitting these limits means coverage may be partial); eight PDCs; latest 25 warning/error/critical Directory Service events per DC over the past 24 hours. Event retention/deletion, namespaces, inaccessible DCs and changing data limit conclusions. Inventory caps and worker failures are explicit; forest-wide native and replication queries can cover a different scope than capped per-DC checks.

Workers run in owned background jobs with 12–180 second budgets; native commands have 20–120 second process timeouts and stdout/stderr draining. Selected-source TCP probes have 15-second worker budgets. Existing endpoint enumeration has a 256-entry/15-second loop budget with 3-second native RPC calls. These are per-step bounds, not a global report deadline; large forests or repeated unreachable hosts can take minutes. Ctrl+C cancels and cleans up owned workers. There is no forced replication, service restart, firewall/configuration edit or dependency installation.

**JSON** contains the complete report, scope, dependencies, structured data and raw output. **CSV** follows the toolkit convention of loaded summary rows, not a complete nested evidence export; use JSON for investigation. Existing files are never overwritten and formula-like CSV cells are neutralized. Exports can contain sensitive topology, account names and event data; choose a suitable local destination.

## Maintenance and validation

Source: `win/modules/Ad-ReplicationHealth.ps1`; assembly: `tests/Sync-AdReplicationHealth.ps1` through `Sync-WindowsToolkit.ps1`. The published `/win` file remains byte-identical to the assembled script. No extra runtime download is required. Tests use synthetic forest/replication/RPC data and real isolated worker/export paths; CI performs no domain-wide queries, DCDiag tests or remote-DC operations. A multi-DC lab is required to validate credentials, WinRM policies, multilingual native output, production topology and actual DRS behavior.

Microsoft references reviewed for syntax and safety:

- [DCDiag tests and DNS flags](https://learn.microsoft.com/en-us/windows-server/administration/windows-commands/dcdiag)
- [Get-ADReplicationFailure](https://learn.microsoft.com/en-us/powershell/module/activedirectory/get-adreplicationfailure)
- [Get-ADReplicationPartnerMetadata](https://learn.microsoft.com/en-us/powershell/module/activedirectory/get-adreplicationpartnermetadata)
- [Windows Time tools and settings](https://learn.microsoft.com/en-us/windows-server/networking/windows-time-service/windows-time-service-tools-and-settings)
- [AD firewall and port requirements](https://learn.microsoft.com/en-us/troubleshoot/windows-server/active-directory/config-firewall-for-ad-domains-and-trusts)
- [Restricting AD RPC to a specific port](https://learn.microsoft.com/en-us/troubleshoot/windows-server/active-directory/restrict-ad-rpc-traffic-to-specific-port) (reference only; no registry changes)
- [Repadmin command reference](https://learn.microsoft.com/en-us/previous-versions/windows/it-pro/windows-server-2012-r2-and-2012/cc770963(v=ws.11))
- [PortQry syntax and RPC endpoint queries](https://learn.microsoft.com/en-us/troubleshoot/windows-server/networking/portqry-command-line-port-scanner-v2)
