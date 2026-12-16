# Read-only endpoint mapper queries. No downloads, service changes or firewall changes.
function Test-PcRpcTarget([string]$Target) {
 if([string]::IsNullOrWhiteSpace($Target) -or $Target.Length -gt 253 -or $Target -match '[\s/\\]' -or $Target.StartsWith('-') -or [Uri]::CheckHostName($Target) -eq [UriHostNameType]::Unknown){throw 'Enter a hostname or IP address, without a URL, port or arguments.'}
}
function Initialize-PcRpcNative {
 if('D0xd.RpcInspector' -as [type]){return}
 Add-Type -TypeDefinition @'
using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Runtime.InteropServices;
namespace D0xd {
 public class RpcEndpoint { public string InterfaceId; public string Version; public string Protocol; public string Address; public string Endpoint; public string Annotation; public string Binding; }
 public class RpcResult { public RpcEndpoint[] Endpoints; public int Status; public bool Complete; public string Limit; }
 public static class RpcInspector {
  [StructLayout(LayoutKind.Sequential)] struct IfId { public Guid Uuid; public ushort Major; public ushort Minor; }
  [DllImport("rpcrt4.dll", CharSet=CharSet.Unicode)] static extern int RpcStringBindingComposeW(string obj, string proto, string address, string endpoint, string options, out IntPtr text);
  [DllImport("rpcrt4.dll", CharSet=CharSet.Unicode)] static extern int RpcBindingFromStringBindingW(string text, out IntPtr binding);
  [DllImport("rpcrt4.dll")] static extern int RpcBindingSetOption(IntPtr binding, uint option, UIntPtr value);
  [DllImport("rpcrt4.dll")] static extern int RpcMgmtEpEltInqBegin(IntPtr binding, uint type, IntPtr iface, uint version, IntPtr obj, out IntPtr context);
  [DllImport("rpcrt4.dll", CharSet=CharSet.Unicode)] static extern int RpcMgmtEpEltInqNextW(IntPtr context, out IfId iface, out IntPtr binding, out Guid obj, out IntPtr annotation);
  [DllImport("rpcrt4.dll")] static extern int RpcMgmtEpEltInqDone(ref IntPtr context);
  [DllImport("rpcrt4.dll", CharSet=CharSet.Unicode)] static extern int RpcBindingToStringBindingW(IntPtr binding, out IntPtr text);
  [DllImport("rpcrt4.dll", CharSet=CharSet.Unicode)] static extern int RpcStringBindingParseW(string binding, out IntPtr obj, out IntPtr proto, out IntPtr address, out IntPtr endpoint, out IntPtr options);
  [DllImport("rpcrt4.dll")] static extern int RpcBindingFree(ref IntPtr binding);
  [DllImport("rpcrt4.dll", CharSet=CharSet.Unicode)] static extern int RpcStringFreeW(ref IntPtr text);
  static string Text(IntPtr ptr) { return ptr==IntPtr.Zero ? "" : Marshal.PtrToStringUni(ptr); }
  static void FreeText(ref IntPtr ptr) { if(ptr!=IntPtr.Zero) RpcStringFreeW(ref ptr); }
  public static RpcResult Query(string address) {
   IntPtr text=IntPtr.Zero, binding=IntPtr.Zero, context=IntPtr.Zero;
   var rows=new List<RpcEndpoint>(); var result=new RpcResult(); int status=0;
   try {
    status=RpcStringBindingComposeW(null,"ncacn_ip_tcp",address,"135",null,out text);
    if(status==0) status=RpcBindingFromStringBindingW(Text(text),out binding);
    // RPC_C_OPT_CALL_TIMEOUT: milliseconds per RPC call. Also bound total enumeration time/rows.
    if(status==0) status=RpcBindingSetOption(binding,12,new UIntPtr(3000));
    if(status==0) status=RpcMgmtEpEltInqBegin(binding,0,IntPtr.Zero,1,IntPtr.Zero,out context);
    if(status!=0) { result.Status=status; return result; }
    var timer=Stopwatch.StartNew();
    while(rows.Count<256 && timer.ElapsedMilliseconds<15000) {
     IfId iface; Guid obj; IntPtr entry=IntPtr.Zero, annotation=IntPtr.Zero, raw=IntPtr.Zero;
     IntPtr o=IntPtr.Zero,p=IntPtr.Zero,a=IntPtr.Zero,e=IntPtr.Zero,opt=IntPtr.Zero;
     try {
      status=RpcMgmtEpEltInqNextW(context,out iface,out entry,out obj,out annotation);
      if(status!=0) break;
      status=RpcBindingToStringBindingW(entry,out raw); if(status!=0) break;
      status=RpcStringBindingParseW(Text(raw),out o,out p,out a,out e,out opt); if(status!=0) break;
      rows.Add(new RpcEndpoint { InterfaceId=iface.Uuid.ToString(), Version=iface.Major+"."+iface.Minor,
       Protocol=Text(p),Address=Text(a),Endpoint=Text(e),Annotation=Text(annotation),Binding=Text(raw) });
     } finally {
      FreeText(ref annotation); FreeText(ref raw); FreeText(ref o); FreeText(ref p); FreeText(ref a); FreeText(ref e); FreeText(ref opt);
      if(entry!=IntPtr.Zero) RpcBindingFree(ref entry);
     }
    }
    result.Status=status;
    result.Complete=status==1772; // RPC_X_NO_MORE_ENTRIES
    result.Limit=result.Complete ? "" : (rows.Count>=256 ? "256 endpoint limit" : (timer.ElapsedMilliseconds>=15000 ? "15 second enumeration budget" : "RPC error"));
    return result;
   } finally {
    result.Endpoints=rows.ToArray();
    if(context!=IntPtr.Zero) RpcMgmtEpEltInqDone(ref context);
    if(binding!=IntPtr.Zero) RpcBindingFree(ref binding);
    FreeText(ref text);
   }
  }
 }
}
'@
}
function Resolve-PcRpcTarget([string]$Target) {
 Test-PcRpcTarget $Target
 $ip=$null;if([Net.IPAddress]::TryParse($Target,[ref]$ip)){return ,@($ip.IPAddressToString)}
 $pending=[Net.Dns]::BeginGetHostAddresses($Target,$null,$null)
 try{if(-not $pending.AsyncWaitHandle.WaitOne(3000)){throw 'DNS resolution timed out after 3 seconds.'};$addresses=@([Net.Dns]::EndGetHostAddresses($pending)|ForEach-Object {$_.IPAddressToString});if(-not $addresses.Count){throw 'DNS returned no addresses.'};return ,$addresses}finally{$pending.AsyncWaitHandle.Close()}
}
function Test-PcRpcTcp([string]$Address,[ValidateRange(1,65535)][int]$Port) {
 $ip=$null;if(-not [Net.IPAddress]::TryParse($Address,[ref]$ip)){throw 'TCP probe requires a resolved IP address.'}
 $client=[Net.Sockets.TcpClient]::new($ip.AddressFamily);$pending=$null
 try{$pending=$client.BeginConnect($ip,$Port,$null,$null);if(-not $pending.AsyncWaitHandle.WaitOne(2000)){return [pscustomobject]@{Address=$Address;Port=$Port;Status='Timeout';Detail='No TCP handshake within 2 seconds.'}};$client.EndConnect($pending);[pscustomobject]@{Address=$Address;Port=$Port;Status='Reachable';Detail='TCP handshake only; RPC bind, authentication and service operations are not tested.'}}
 catch{[pscustomobject]@{Address=$Address;Port=$Port;Status='Failed';Detail=$_.Exception.GetBaseException().Message}}
 finally{if($pending){$pending.AsyncWaitHandle.Close()};$client.Dispose()}
}
function Get-PcRpcEndpoints([string]$Address) {Initialize-PcRpcNative;[D0xd.RpcInspector]::Query($Address)}
function Get-PcRpcDiagnosis([string]$Target) {
 Test-PcRpcTarget $Target
 try{$addresses=Resolve-PcRpcTarget $Target}catch{return [pscustomobject]@{Target=$Target;Status='DNS failed';Detail=$_.Exception.Message;Addresses=@();Address='';Mapper=$null;Enumeration=$null}}
 # Probe one explicit address; do not imply all DNS addresses have been tested.
 $address=[string]$addresses[0];$mapper=Test-PcRpcTcp $address 135;$enumeration=$null;$status='Mapper TCP '+$mapper.Status;$detail=$mapper.Detail
 if($mapper.Status -eq 'Reachable'){
  try{$enumeration=Get-PcRpcEndpoints $address;$status=if($enumeration.Complete){'Enumeration complete'}else{'Enumeration incomplete'};$detail='RPC status '+$enumeration.Status+' | '+$enumeration.Limit
   if($enumeration.Status -eq 5){$detail+=' | Access denied to endpoint enumeration; TCP connectivity alone does not grant RPC permissions.'}
  }catch{$status='Enumeration unavailable';$detail=$_.Exception.GetBaseException().Message}
 }
 [pscustomobject]@{Target=$Target;Status=$status;Detail=$detail;Addresses=@($addresses);Address=$address;Mapper=$mapper;Enumeration=$enumeration}
}
function Get-PcRpcEndpointPort($Endpoint) {
 $port=0
 if($Endpoint.Protocol -ne 'ncacn_ip_tcp' -or [string]$Endpoint.Endpoint -notmatch '^\d{1,5}$' -or -not [int]::TryParse([string]$Endpoint.Endpoint,[ref]$port) -or $port -lt 1 -or $port -gt 65535){return $null}
 $port
}
function Start-PcRpcDiagnostics {
 $target=Read-PcInput 'RPC server hostname or IP [localhost]';if(-not $target){$target='localhost'}
 $report=Get-PcRpcDiagnosis $target;$state=@{}
 while($true){
  $rows=@();if($report.Enumeration){$number=0;$rows=@(foreach($endpoint in $report.Enumeration.Endpoints){$number++;[pscustomobject]@{Id=[string]$number;Label=($endpoint.Protocol+' | '+$endpoint.Endpoint+' | '+$endpoint.InterfaceId);Detail=($endpoint.Annotation -replace '[\x00-\x1f\x7f]',' ');Record=$endpoint}})}
  $choice=Show-PcMenu -Title 'RPC endpoint and connectivity diagnostics' -Items $rows -State $state -Filterable -Commands @{R='Refresh';D='Diagnosis'} -HeaderLines @(
   ($report.Status+' | '+$report.Detail),('Requested: '+$target+' | Tested address: '+$report.Address),
   ('DNS addresses: '+($report.Addresses -join ', ')),
   'Select an endpoint to inspect and optionally probe its TCP port. R: refresh | D: diagnosis.',
   '256 endpoint / 15s enumeration budget; each RPC call up to 3s. Local/named-pipe endpoints are displayed only.',
   'Port 135 reachability does not prove service reachability; enumeration does not test an application RPC operation.')
  if($choice.Action -eq 'Back'){return}
  if($choice.Action -eq 'Command'){if($choice.Command -eq 'R'){$report=Get-PcRpcDiagnosis $target}else{$report|ConvertTo-Json -Depth 8|Out-Host;Wait-PcMenuReturn};continue}
  if($choice.Action -eq 'Select'){
   $endpoint=$choice.Item.Record;$endpoint|ConvertTo-Json -Depth 4|Out-Host;$port=Get-PcRpcEndpointPort $endpoint
   if($null -ne $port -and (Read-Host ('TCP probe '+$report.Address+':'+$port+'? [y/N]')) -match '^(?i:y|yes)$'){
    # Ignore any address advertised in the binding: probe only the originally resolved target.
    Test-PcRpcTcp $report.Address $port|Format-List|Out-Host
   }
   Wait-PcMenuReturn
  }
 }
}
