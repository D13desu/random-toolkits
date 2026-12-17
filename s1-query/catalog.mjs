// Curated read-query templates; no credentials or runtime API access.
export const catalog = [
  {
    "Id": "activity",
    "Title": "Event count by device and category",
    "Category": "Everyday summaries",
    "Filter": "event.category = *",
    "SummaryBy": [
      "endpoint.name",
      "event.category"
    ],
    "Fields": [
      "endpoint.name",
      "event.time",
      "event.category",
      "event.type"
    ],
    "Description": "Counts visible telemetry, not a certificate of endpoint coverage. Missing categories may reflect agent policy, retention or ingestion.",
    "Docs": "powerqueries-group-command.html",
    "Parameters": []
  },
  {
    "Id": "dns",
    "Title": "Most frequent DNS requests",
    "Category": "Everyday summaries",
    "Filter": "event.category = \"dns\" AND event.dns.request = *",
    "SummaryBy": [
      "endpoint.name",
      "event.dns.request"
    ],
    "Fields": [
      "endpoint.name",
      "event.time",
      "event.category",
      "event.type",
      "event.dns.request",
      "src.process.name"
    ],
    "Description": "DNS requests observed by the agent, including unresolved requests; not proof of a successful connection.",
    "Docs": "dns.html",
    "Parameters": []
  },
  {
    "Id": "outbound",
    "Title": "Outbound connections by process and destination",
    "Category": "Everyday summaries",
    "Filter": "event.type = \"IP Connect\" AND event.network.direction = \"OUTGOING\"",
    "SummaryBy": [
      "endpoint.name",
      "src.process.name",
      "dst.ip.address",
      "dst.port.number"
    ],
    "Fields": [
      "endpoint.name",
      "event.time",
      "event.category",
      "event.type",
      "event.network.direction",
      "event.network.connectionStatus",
      "src.process.name",
      "dst.ip.address",
      "dst.port.number"
    ],
    "Description": "Recorded outgoing connection attempts; status matters. Does not cover every protocol or prove successful data transfer.",
    "Docs": "network-actions.html",
    "Parameters": []
  },
  {
    "Id": "failed-logins",
    "Title": "Failed logins by user and device",
    "Category": "Everyday summaries",
    "Filter": "event.category = \"logins\" AND event.login.loginIsSuccessful = false",
    "SummaryBy": [
      "endpoint.name",
      "event.login.userName",
      "event.login.failureReason"
    ],
    "Fields": [
      "endpoint.name",
      "event.time",
      "event.category",
      "event.type",
      "event.login.userName",
      "event.login.loginIsSuccessful",
      "event.login.failureReason"
    ],
    "Description": "Only explicit failed login events. Login telemetry and available fields vary by OS and collection policy.",
    "Docs": "logins.html",
    "Parameters": []
  },
  {
    "Id": "scripts",
    "Title": "PowerShell and script interpreter executions",
    "Category": "Everyday summaries",
    "Filter": "event.type = \"Process Creation\" AND tgt.process.name in:anycase (\"powershell.exe\", \"pwsh.exe\", \"cmd.exe\", \"wscript.exe\", \"cscript.exe\", \"mshta.exe\", \"bash\", \"sh\", \"python\", \"python3\")",
    "SummaryBy": [
      "endpoint.name",
      "tgt.process.name",
      "tgt.process.cmdline"
    ],
    "Fields": [
      "endpoint.name",
      "event.time",
      "event.category",
      "event.type",
      "src.process.name",
      "tgt.process.name",
      "tgt.process.cmdline"
    ],
    "Description": "New process executions, grouped by the launched interpreter and command line. Legitimate administrative activity also matches.",
    "Docs": "process-event-types.html#process-creation",
    "Parameters": []
  },
  {
    "Id": "temp-execution",
    "Title": "Executions from temporary/download folders",
    "Category": "Everyday summaries",
    "Filter": "event.type = \"Process Creation\" AND tgt.process.image.path contains (\"\\\\Temp\\\\\", \"\\\\Downloads\\\\\", \"/tmp/\", \"/var/tmp/\")",
    "SummaryBy": [
      "endpoint.name",
      "tgt.process.image.path",
      "tgt.process.cmdline"
    ],
    "Fields": [
      "endpoint.name",
      "event.time",
      "event.category",
      "event.type",
      "tgt.process.image.path",
      "tgt.process.cmdline"
    ],
    "Description": "Common path fragments only; renamed/localised/custom folders can be missed. Location alone does not establish maliciousness.",
    "Docs": "process-event-types.html#process-creation",
    "Parameters": []
  },
  {
    "Id": "services-tasks",
    "Title": "Service and scheduled-task activity candidates",
    "Category": "Everyday summaries",
    "Filter": "event.category = \"scheduled_task\" OR (event.type = \"Process Creation\" AND tgt.process.name in:anycase (\"sc.exe\", \"schtasks.exe\")) OR registry.keyPath contains \"\\\\SYSTEM\\\\CurrentControlSet\\\\Services\\\\\"",
    "SummaryBy": [
      "endpoint.name",
      "event.type",
      "src.process.name"
    ],
    "Fields": [
      "endpoint.name",
      "event.time",
      "event.category",
      "event.type",
      "task.name",
      "registry.keyPath",
      "src.process.name",
      "tgt.process.name"
    ],
    "Description": "Task events, service-registry activity and service/task command executions. Not a complete audit of service changes; commands may be read-only and attempted changes may fail.",
    "Docs": "scheduled-tasks-event-types.html#task-register",
    "Parameters": []
  },
  {
    "Id": "iis-children",
    "Title": "IIS worker process child executions",
    "Category": "Everyday summaries",
    "Filter": "event.type = \"Process Creation\" AND src.process.name = \"w3wp.exe\"",
    "SummaryBy": [
      "endpoint.name",
      "tgt.process.name",
      "tgt.process.cmdline"
    ],
    "Fields": [
      "endpoint.name",
      "event.time",
      "event.category",
      "event.type",
      "src.process.name",
      "tgt.process.name",
      "tgt.process.cmdline"
    ],
    "Description": "Direct process creations attributed to w3wp.exe. Review all children; neither a match nor an empty result proves compromise or safety.",
    "Docs": "process-event-types.html#process-creation",
    "Parameters": []
  },
  {
    "Id": "domain",
    "Title": "Domain / DNS investigation",
    "Category": "Investigation templates",
    "Filter": "event.category = \"dns\" AND event.dns.request {{DomainMatch}} {{Domain}}",
    "SummaryBy": [
      "endpoint.name",
      "event.dns.request",
      "src.process.name"
    ],
    "Fields": [
      "endpoint.name",
      "event.time",
      "event.category",
      "event.type",
      "event.dns.request",
      "src.process.name"
    ],
    "Description": "DNS telemetry only, not URL/proxy history. Contains mode is a substring search and may also match unrelated names.",
    "Docs": "dns.html",
    "Parameters": [
      {
        "Name": "Domain",
        "Kind": "Text",
        "Default": ""
      },
      {
        "Name": "Match",
        "Kind": "Enum",
        "Default": "Exact",
        "AllowedValues": [
          "Exact",
          "Contains"
        ]
      }
    ]
  },
  {
    "Id": "ip",
    "Title": "IP address investigation",
    "Category": "Investigation templates",
    "Filter": "{{IpFilter}}",
    "SummaryBy": [
      "endpoint.name",
      "src.process.name",
      "src.ip.address",
      "dst.ip.address",
      "event.network.direction"
    ],
    "Fields": [
      "endpoint.name",
      "event.time",
      "event.category",
      "event.type",
      "src.ip.address",
      "dst.ip.address",
      "src.process.name",
      "event.network.direction"
    ],
    "Description": "Exact recorded IP address match. IPv6 text representation can differ; DNS answers and URLs are not searched.",
    "Docs": "network-actions.html",
    "Parameters": [
      {
        "Name": "IP",
        "Kind": "IP",
        "Default": ""
      },
      {
        "Name": "Direction",
        "Kind": "Enum",
        "Default": "Both",
        "AllowedValues": [
          "Both",
          "Source",
          "Destination"
        ]
      }
    ]
  },
  {
    "Id": "hash",
    "Title": "File hash investigation",
    "Category": "Investigation templates",
    "Filter": "{{HashFilter}}",
    "SummaryBy": [
      "endpoint.name",
      "event.type",
      "src.process.name",
      "tgt.file.path"
    ],
    "Fields": [
      "endpoint.name",
      "event.time",
      "event.category",
      "event.type",
      "src.process.image.sha256",
      "tgt.process.image.sha256",
      "tgt.file.sha256"
    ],
    "Description": "MD5/SHA-1/SHA-256 is selected by validated hexadecimal length. Searches source/target process images and target files; missing hashes are not non-matches proving absence.",
    "Docs": "process-event-types.html#process-creation",
    "Parameters": [
      {
        "Name": "Hash",
        "Kind": "Hash",
        "Default": ""
      }
    ]
  },
  {
    "Id": "process",
    "Title": "Process name or path investigation",
    "Category": "Investigation templates",
    "Filter": "src.process.name contains {{Process}} OR src.process.image.path contains {{Process}} OR tgt.process.name contains {{Process}} OR tgt.process.image.path contains {{Process}}",
    "SummaryBy": [
      "endpoint.name",
      "event.type",
      "src.process.name",
      "tgt.process.name"
    ],
    "Fields": [
      "endpoint.name",
      "event.time",
      "event.category",
      "event.type",
      "src.process.name",
      "src.process.image.path",
      "tgt.process.name",
      "tgt.process.image.path",
      "src.process.parent.name"
    ],
    "Description": "Substring match across source/target names and image paths, including associated telemetry. Raw details retain available ancestry; this is not a reconstructed process tree.",
    "Docs": "process-event-types.html#process-creation",
    "Parameters": [
      {
        "Name": "Process",
        "Kind": "Text",
        "Default": ""
      }
    ]
  },
  {
    "Id": "command",
    "Title": "Command-line search",
    "Category": "Investigation templates",
    "Filter": "src.process.cmdline contains {{Text}} OR tgt.process.cmdline contains {{Text}}",
    "SummaryBy": [
      "endpoint.name",
      "event.type",
      "src.process.name",
      "tgt.process.name"
    ],
    "Fields": [
      "endpoint.name",
      "event.time",
      "event.category",
      "event.type",
      "src.process.cmdline",
      "tgt.process.cmdline"
    ],
    "Description": "Literal substring search in recorded source/target command lines. Encoded content is not decoded and truncated/missing command lines can hide activity.",
    "Docs": "process-event-types.html#process-creation",
    "Parameters": [
      {
        "Name": "Text",
        "Kind": "Text",
        "Default": ""
      }
    ]
  },
  {
    "Id": "user",
    "Title": "User activity investigation",
    "Category": "Investigation templates",
    "Filter": "event.login.userName = {{User}} OR event.login.tgt.user.name = {{User}} OR src.process.user = {{User}} OR tgt.process.user = {{User}}",
    "SummaryBy": [
      "endpoint.name",
      "event.type",
      "src.process.user",
      "event.login.userName"
    ],
    "Fields": [
      "endpoint.name",
      "event.time",
      "event.category",
      "event.type",
      "event.login.userName",
      "event.login.tgt.user.name",
      "src.process.user",
      "tgt.process.user"
    ],
    "Description": "Exact recorded identity string. DOMAIN\\user, UPN and bare usernames are not automatically treated as the same identity; rerun for alternate forms.",
    "Docs": "logins.html",
    "Parameters": [
      {
        "Name": "User",
        "Kind": "Text",
        "Default": ""
      }
    ]
  },
  {
    "Id": "path",
    "Title": "File/path activity investigation",
    "Category": "Investigation templates",
    "Filter": "tgt.file.path contains {{Path}} OR src.process.image.path contains {{Path}} OR tgt.process.image.path contains {{Path}}",
    "SummaryBy": [
      "endpoint.name",
      "event.type",
      "tgt.file.path"
    ],
    "Fields": [
      "endpoint.name",
      "event.time",
      "event.category",
      "event.type",
      "tgt.file.path",
      "src.process.image.path",
      "tgt.process.image.path"
    ],
    "Description": "Substring search of file events and process image paths, including creation/modification/execution when collected. Paths in arbitrary command-line arguments are not included.",
    "Docs": "files-event-types.html#file-creation",
    "Parameters": [
      {
        "Name": "Path",
        "Kind": "Text",
        "Default": ""
      }
    ]
  },
  {
    "Id": "parent-child",
    "Title": "Parent to child process investigation",
    "Category": "Investigation templates",
    "Filter": "event.type = \"Process Creation\" AND src.process.name = {{Parent}} AND tgt.process.name = {{Child}}",
    "SummaryBy": [
      "endpoint.name",
      "src.process.name",
      "tgt.process.name",
      "tgt.process.cmdline"
    ],
    "Fields": [
      "endpoint.name",
      "event.time",
      "event.category",
      "event.type",
      "src.process.name",
      "tgt.process.name",
      "tgt.process.cmdline"
    ],
    "Description": "Exact creator and newly launched executable names, e.g. w3wp.exe and powershell.exe. Not a search for arbitrary distant ancestors.",
    "Docs": "process-event-types.html#process-creation",
    "Parameters": [
      {
        "Name": "Parent",
        "Kind": "Text",
        "Default": ""
      },
      {
        "Name": "Child",
        "Kind": "Text",
        "Default": ""
      }
    ]
  },
  {
    "Id": "incident",
    "Title": "Activity around an incident",
    "Category": "Investigation templates",
    "Filter": "event.category = *",
    "SummaryBy": [
      "endpoint.name",
      "event.category",
      "event.type"
    ],
    "Fields": [
      "endpoint.name",
      "event.time",
      "event.category",
      "event.type"
    ],
    "Description": "Uses the supplied UTC timestamp plus/minus the selected minutes as an anchored window. All visible activity for selected devices; correlate records rather than assuming causation.",
    "Docs": "powerqueries-cheat-sheet.html",
    "Parameters": [
      {
        "Name": "IncidentUtc",
        "Kind": "Utc",
        "Default": ""
      },
      {
        "Name": "Minutes",
        "Kind": "Minutes",
        "Default": "15"
      }
    ]
  },
  {
    "Id": "storyline",
    "Title": "Process storyline activity",
    "Category": "Troubleshooting and investigations",
    "Filter": "src.process.storyline.id = {{Storyline}} OR tgt.process.storyline.id = {{Storyline}} OR src.process.parent.storyline.id = {{Storyline}}",
    "SummaryBy": [
      "endpoint.name",
      "agent.uuid",
      "event.category",
      "event.type",
      "src.process.name",
      "tgt.process.name"
    ],
    "Fields": [
      "endpoint.name",
      "agent.uuid",
      "event.time",
      "event.type",
      "src.process.storyline.id",
      "tgt.process.storyline.id",
      "src.process.parent.storyline.id"
    ],
    "Description": "Exact recorded storyline ID across source, target and source-parent fields, including related process/file/DNS/network telemetry when available. Not a reconstructed process tree or proof of complete descendant coverage.",
    "Docs": "process-event-types.html#process-creation",
    "Parameters": [
      {
        "Name": "Storyline",
        "Kind": "Text",
        "Default": ""
      }
    ]
  },
  {
    "Id": "dns-failures",
    "Title": "DNS request failures",
    "Category": "Troubleshooting and investigations",
    "Filter": "event.type = \"DNS Unresolved\"",
    "SummaryBy": [
      "endpoint.name",
      "agent.uuid",
      "event.dns.request",
      "src.process.name",
      "event.dns.responseCode"
    ],
    "Fields": [
      "endpoint.name",
      "agent.uuid",
      "event.time",
      "event.type",
      "event.dns.request",
      "event.dns.responseCode",
      "src.process.name"
    ],
    "Description": "Explicit DNS Unresolved events, with optional domain/process substrings. Does not guess failure from a missing response code, distinguish every DNS failure cause or prove a device-wide DNS outage.",
    "Docs": "dns.html",
    "Parameters": [
      {
        "Name": "Domain",
        "Kind": "Text",
        "Default": "",
        "Optional": true
      },
      {
        "Name": "Process",
        "Kind": "Text",
        "Default": "",
        "Optional": true
      }
    ]
  },
  {
    "Id": "connection-failures",
    "Title": "Connection failures / non-success statuses",
    "Category": "Troubleshooting and investigations",
    "Filter": "event.type = \"IP Connect\" AND event.network.connectionStatus = * AND event.network.connectionStatus != \"SUCCESS\"",
    "SummaryBy": [
      "endpoint.name",
      "agent.uuid",
      "src.process.name",
      "dst.ip.address",
      "dst.port.number",
      "event.network.connectionStatus"
    ],
    "Fields": [
      "endpoint.name",
      "agent.uuid",
      "event.time",
      "event.type",
      "event.network.connectionStatus",
      "src.process.name",
      "dst.ip.address",
      "dst.port.number"
    ],
    "Description": "Recorded IP Connect statuses other than the documented SUCCESS value. Unknown/pending statuses may also match; optionally enter a verified failure status from your console. These are connection observations, not proof of firewall blocking or network-wide failure.",
    "Docs": "network-actions.html",
    "Parameters": [
      {
        "Name": "DestinationIP",
        "Kind": "IP",
        "Default": "",
        "Optional": true
      },
      {
        "Name": "Port",
        "Kind": "Port",
        "Default": "",
        "Optional": true
      },
      {
        "Name": "Process",
        "Kind": "Text",
        "Default": "",
        "Optional": true
      },
      {
        "Name": "FailureStatus",
        "Kind": "Text",
        "Default": "",
        "Optional": true
      }
    ]
  },
  {
    "Id": "remote-logins",
    "Title": "Remote logins",
    "Category": "Troubleshooting and investigations",
    "Filter": "event.category = \"logins\" AND {{RemoteTypes}}",
    "SummaryBy": [
      "endpoint.name",
      "agent.uuid",
      "event.login.userName",
      "src.endpoint.ip.address",
      "event.login.type",
      "event.login.loginIsSuccessful"
    ],
    "Fields": [
      "endpoint.name",
      "agent.uuid",
      "event.time",
      "event.type",
      "event.login.userName",
      "event.login.tgt.user.name",
      "src.endpoint.ip.address",
      "event.login.type",
      "event.login.loginIsSuccessful",
      "event.login.failureReason"
    ],
    "Description": "RDP/cached remote interactive logins by default; optionally include network logon types. Shows recorded success/failure, including unknown outcomes. Network authentication is not proof of an interactive session; OS/policy coverage varies.",
    "Docs": "logins.html",
    "Parameters": [
      {
        "Name": "User",
        "Kind": "Text",
        "Default": "",
        "Optional": true
      },
      {
        "Name": "SourceIP",
        "Kind": "IP",
        "Default": "",
        "Optional": true
      },
      {
        "Name": "LogonMode",
        "Kind": "Enum",
        "Default": "RDP",
        "AllowedValues": [
          "RDP",
          "Network and RDP"
        ]
      }
    ]
  },
  {
    "Id": "service-installation",
    "Title": "Service creation / remote administration commands",
    "Category": "Troubleshooting and investigations",
    "Filter": "event.type = \"Process Creation\" AND ((tgt.process.name = \"sc.exe\" AND tgt.process.cmdline contains \" create \") OR (tgt.process.name in:anycase (\"powershell.exe\", \"pwsh.exe\") AND tgt.process.cmdline contains \"New-Service\") OR tgt.process.name in:anycase (\"psexec.exe\", \"psexec64.exe\", \"paexec.exe\"))",
    "SummaryBy": [
      "endpoint.name",
      "agent.uuid",
      "src.process.user",
      "src.process.name",
      "tgt.process.name",
      "tgt.process.cmdline"
    ],
    "Fields": [
      "endpoint.name",
      "agent.uuid",
      "event.time",
      "event.type",
      "src.process.user",
      "tgt.process.user",
      "src.process.name",
      "tgt.process.name",
      "tgt.process.cmdline"
    ],
    "Description": "Service-creation command candidates and PsExec/PAExec launches. Remote tools may create a helper service, but a launch does not prove installation or successful execution. Legitimate administration matches; renamed tools, encoded commands, APIs and spacing variants can be missed.",
    "Docs": "process-event-types.html#process-creation",
    "Parameters": [
      {
        "Name": "User",
        "Kind": "Text",
        "Default": "",
        "Optional": true
      }
    ]
  },
  {
    "Id": "security-tampering",
    "Title": "Security / logging tampering command candidates",
    "Category": "Troubleshooting and investigations",
    "Filter": "event.type = \"Process Creation\" AND ((tgt.process.name = \"wevtutil.exe\" AND tgt.process.cmdline contains (\" cl \", \" clear-log \", \"/e:false\")) OR (tgt.process.name = \"auditpol.exe\" AND tgt.process.cmdline contains (\"/success:disable\", \"/failure:disable\")) OR (tgt.process.name in:anycase (\"powershell.exe\", \"pwsh.exe\") AND tgt.process.cmdline contains (\"Set-MpPreference\", \"Add-MpPreference\", \"Clear-EventLog\")) OR (tgt.process.name in:anycase (\"sc.exe\", \"net.exe\", \"powershell.exe\", \"pwsh.exe\") AND tgt.process.cmdline contains (\" stop \", \" config \", \"Stop-Service\", \"Set-Service\") AND tgt.process.cmdline contains (\"WinDefend\", \"Sense\", \"SentinelAgent\", \"EventLog\")))",
    "SummaryBy": [
      "endpoint.name",
      "agent.uuid",
      "src.process.user",
      "tgt.process.name",
      "tgt.process.cmdline"
    ],
    "Fields": [
      "endpoint.name",
      "agent.uuid",
      "event.time",
      "event.type",
      "src.process.user",
      "tgt.process.user",
      "src.process.name",
      "tgt.process.name",
      "tgt.process.cmdline"
    ],
    "Description": "Command-line candidates affecting logging/security configuration or named services. No argument evaluation, decoding or success verification; legitimate configuration also matches and commands can fail. This is not a tampering verdict or coverage of every security product.",
    "Docs": "process-event-types.html#process-creation",
    "Parameters": [
      {
        "Name": "Process",
        "Kind": "Text",
        "Default": "",
        "Optional": true
      },
      {
        "Name": "User",
        "Kind": "Text",
        "Default": "",
        "Optional": true
      }
    ]
  },
  {
    "Id": "download-execution",
    "Title": "Downloaded files followed by execution (candidates)",
    "Category": "Troubleshooting and investigations",
    "Filter": "event.type = \"File Creation\" AND agent.uuid = * AND agent.uuid != \"\" AND tgt.file.path = * AND tgt.file.path != \"\" AND event.time = * AND tgt.file.path contains {{File}} AND tgt.file.origin.locationPath matches \"^https?://\"",
    "SummaryBy": [],
    "Fields": [
      "endpoint.name",
      "agent.uuid",
      "event.time",
      "event.type",
      "event.id",
      "tgt.file.path",
      "tgt.file.origin.locationPath",
      "src.process.name",
      "tgt.process.image.path",
      "tgt.process.name",
      "tgt.process.cmdline"
    ],
    "Description": "Correlates HTTP(S)-origin file creation and a later process creation on the same agent UUID and exact recorded path within the chosen minutes. A path match does not prove file-content identity; changed/renamed paths, scripts launched through interpreters, absent origin fields and case differences can be missed. Review both event IDs.",
    "Docs": "files.html; powerqueries-join-command.html",
    "Parameters": [
      {
        "Name": "File",
        "Kind": "Text",
        "Default": ""
      },
      {
        "Name": "WithinMinutes",
        "Kind": "Minutes",
        "Default": "15"
      }
    ],
    "PowerQueryOnly": true,
    "OutputNote": "PowerQuery correlation output contains matching download/execution pairs, not event counts. Downloaded/executed times use EDR epoch milliseconds; no hash/content identity is inferred. Multiple downloads or launches can yield multiple pairs."
  }
];
