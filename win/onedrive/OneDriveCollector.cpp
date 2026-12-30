// Read-only OneDrive diagnostics. Registry discovery and factory activation adapted
// from Rodney Viana's ODSyncUtil, MIT, fd8f3a6beed46509529aba9415762e4ba6778796.
// See LICENSE-ODSyncUtil.txt and THIRD-PARTY-NOTICES.md. Built only in CI.
#define WIN32_LEAN_AND_MEAN
#define SECURITY_WIN32
#include <windows.h>
#include <sddl.h>
#include <objbase.h>
#include <security.h>
#include <secext.h>
#include <wtsapi32.h>
#include <tlhelp32.h>
#include <winrt/base.h>
#include <winrt/Windows.Storage.Provider.h>
#include <algorithm>
#include <iostream>
#include <sstream>
#include <string>
#include <vector>
using namespace winrt::Windows::Storage::Provider;
constexpr auto Version = "0.1.0";
constexpr DWORD MaximumRoots = 64;
struct Handle { HANDLE h = nullptr; ~Handle(){if(h && h!=INVALID_HANDLE_VALUE)CloseHandle(h);} };
struct Key { HKEY h = nullptr; ~Key(){if(h)RegCloseKey(h);} };
std::string utf8(std::wstring const& s) {
 if(s.empty())return "";
 int size=WideCharToMultiByte(CP_UTF8,WC_ERR_INVALID_CHARS,s.data(),static_cast<int>(s.size()),nullptr,0,nullptr,nullptr);
 if(!size)return "[invalid UTF-16]";
 std::string r(size,0);WideCharToMultiByte(CP_UTF8,WC_ERR_INVALID_CHARS,s.data(),static_cast<int>(s.size()),&r[0],size,nullptr,nullptr);return r;
}
std::string quote(std::wstring s) {
 if(s.size()>4096)s=s.substr(0,4096); // Output fields and aggregate output are bounded.
 auto input=utf8(s);std::ostringstream o;o<<'"';
 for(unsigned char c:input){if(c=='"' || c=='\\')o<<'\\'<<c;else if(c<32){char hex[7];sprintf_s(hex,"\\u%04x",c);o<<hex;}else o<<c;}o<<'"';return o.str();
}
std::string code(LONG value){char b[16];sprintf_s(b,"0x%08X",static_cast<unsigned int>(value));return b;}
std::wstring tokenSid(HANDLE process) {
 Handle token;if(!OpenProcessToken(process,TOKEN_QUERY,&token.h))winrt::throw_last_error();
 DWORD size=0;GetTokenInformation(token.h,TokenUser,nullptr,0,&size);if(size==0 || size>65536)winrt::throw_last_error();
 std::vector<BYTE> bytes(size);if(!GetTokenInformation(token.h,TokenUser,bytes.data(),size,&size))winrt::throw_last_error();
 LPWSTR text=nullptr;if(!ConvertSidToStringSidW(reinterpret_cast<TOKEN_USER*>(bytes.data())->User.Sid,&text))winrt::throw_last_error();
 std::wstring sid(text);LocalFree(text);return sid;
}
std::wstring readText(HKEY base,std::wstring const& path,std::wstring const& name) {
 Key key;LONG e=RegOpenKeyExW(base,path.c_str(),0,KEY_QUERY_VALUE|KEY_WOW64_64KEY,&key.h);if(e!=ERROR_SUCCESS)throw winrt::hresult_error(HRESULT_FROM_WIN32(e));
 DWORD type=0,size=0;e=RegQueryValueExW(key.h,name.c_str(),nullptr,&type,nullptr,&size);
 if(e!=ERROR_SUCCESS || (type!=REG_SZ && type!=REG_EXPAND_SZ) || size<2 || size>8192)throw winrt::hresult_error(HRESULT_FROM_WIN32(e==ERROR_SUCCESS?ERROR_INVALID_DATA:e));
 std::vector<wchar_t> b(size/2+1,0);e=RegQueryValueExW(key.h,name.c_str(),nullptr,&type,reinterpret_cast<BYTE*>(b.data()),&size);
 if(e!=ERROR_SUCCESS)throw winrt::hresult_error(HRESULT_FROM_WIN32(e));return std::wstring(b.data()); // Do not expand untrusted registry strings.
}
std::wstring optionalText(HKEY base,std::wstring const& path,std::wstring const& name){try{return readText(base,path,name);}catch(winrt::hresult_error const&){return L"";}}
std::wstring sessionText(DWORD session,WTS_INFO_CLASS info) {
 LPWSTR p=nullptr;DWORD bytes=0;if(!WTSQuerySessionInformationW(WTS_CURRENT_SERVER_HANDLE,session,info,&p,&bytes))return L"";
 std::wstring text=(p && bytes>=2)?std::wstring(p):L"";if(p)WTSFreeMemory(p);return text;
}
std::wstring currentName() {
 wchar_t name[512]={};ULONG size=512;if(!GetUserNameExW(NameSamCompatible,name,&size))return L"";return name;
}
DWORD osBuild() {
 using RtlVersion=LONG(WINAPI*)(OSVERSIONINFOW*);auto address=GetProcAddress(GetModuleHandleW(L"ntdll.dll"),"RtlGetVersion");RtlVersion p=nullptr;static_assert(sizeof(p)==sizeof(address),"Function pointer size");memcpy(&p,&address,sizeof(p));
 OSVERSIONINFOW v={};v.dwOSVersionInfoSize=sizeof(v);if(!p || p(&v)!=0)return 0;return v.dwBuildNumber;
}
std::wstring fileVersion(std::wstring const& path) {
 DWORD dummy=0,size=GetFileVersionInfoSizeW(path.c_str(),&dummy);if(size==0 || size>4*1024*1024)return L"";
 std::vector<BYTE> data(size);if(!GetFileVersionInfoW(path.c_str(),0,size,data.data()))return L"";
 VS_FIXEDFILEINFO* info=nullptr;UINT count=0;if(!VerQueryValueW(data.data(),L"\\",reinterpret_cast<void**>(&info),&count) || count<sizeof(*info) || info->dwSignature!=0xFEEF04BD)return L"";
 return std::to_wstring(HIWORD(info->dwFileVersionMS))+L"."+std::to_wstring(LOWORD(info->dwFileVersionMS))+L"."+std::to_wstring(HIWORD(info->dwFileVersionLS))+L"."+std::to_wstring(LOWORD(info->dwFileVersionLS));
}
struct Clients {std::string json="[]";std::string status="Stopped";};
Clients clients(std::wstring const& sid,DWORD session) {
 Clients out;Handle snapshot;snapshot.h=CreateToolhelp32Snapshot(TH32CS_SNAPPROCESS,0);if(snapshot.h==INVALID_HANDLE_VALUE){out.status="Unknown";return out;}
 PROCESSENTRY32W e={};e.dwSize=sizeof(e);std::ostringstream rows;rows<<'[';unsigned count=0;bool failed=false;
 if(!Process32FirstW(snapshot.h,&e)){out.status="Unknown";return out;}
 do {
  if(_wcsicmp(e.szExeFile,L"OneDrive.exe")!=0)continue;DWORD ownSession=0;
  if(!ProcessIdToSessionId(e.th32ProcessID,&ownSession)){failed=true;continue;}if(ownSession!=session)continue;
  Handle process;process.h=OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION,FALSE,e.th32ProcessID);if(!process.h){failed=true;continue;}
  try {if(tokenSid(process.h)!=sid)continue;}catch(winrt::hresult_error const&){failed=true;continue;}
  wchar_t path[32768]={};DWORD length=32768;std::wstring image;if(QueryFullProcessImageNameW(process.h,0,path,&length))image.assign(path,length);
  if(count++)rows<<',';rows<<"{\"Pid\":"<<e.th32ProcessID<<",\"Version\":"<<quote(fileVersion(image))<<",\"ImagePath\":"<<quote(image)<<'}';
  if(count>=64){failed=true;break;}
 }while(Process32NextW(snapshot.h,&e));
 if(GetLastError()!=ERROR_NO_MORE_FILES)failed=true;
 rows<<']';out.json=rows.str();out.status=count?"Running":(failed?"Unknown":"Stopped");return out;
}
struct Root {std::wstring id,path,account,library,service;std::string metadataError;};
std::vector<Root> roots(std::wstring const& sid,bool& complete,std::string& issue) {
 constexpr auto base=L"SOFTWARE\\Microsoft\\Windows\\CurrentVersion\\Explorer\\SyncRootManager";
 Key key;LONG e=RegOpenKeyExW(HKEY_LOCAL_MACHINE,base,0,KEY_ENUMERATE_SUB_KEYS|KEY_WOW64_64KEY,&key.h);
 if(e==ERROR_FILE_NOT_FOUND)return {};if(e!=ERROR_SUCCESS){complete=false;issue="RegistryUnavailable "+code(e);return {};}
 std::vector<Root> result;std::wstring prefix=L"OneDrive!"+sid+L"!";
 for(DWORD index=0;index<8192;++index){
  wchar_t name[1024]={};DWORD length=1024;e=RegEnumKeyExW(key.h,index,name,&length,nullptr,nullptr,nullptr,nullptr);
  if(e==ERROR_NO_MORE_ITEMS)return result;if(e!=ERROR_SUCCESS){complete=false;issue="RegistryEnumerationFailed "+code(e);return result;}
  std::wstring id(name,length);if(id.compare(0,prefix.size(),prefix)!=0)continue;
  if(result.size()>=MaximumRoots){complete=false;issue="Sync-root limit 64 reached";return result;}
  Root root;root.id=id;root.service=id.substr(prefix.size());root.service=root.service.substr(0,root.service.find(L'|'));
  try{root.path=readText(HKEY_LOCAL_MACHINE,std::wstring(base)+L"\\"+id+L"\\UserSyncRoots",sid);}catch(winrt::hresult_error const& ex){root.metadataError="RootPathUnavailable "+code(ex.code());}
  auto last=root.path.find_last_of(L"\\/");root.library=last==std::wstring::npos?root.path:root.path.substr(last+1);
  if(root.service==L"Personal" || (root.service.size()<=16 && root.service.compare(0,8,L"Business")==0)){
   auto accountKey=L"SOFTWARE\\Microsoft\\OneDrive\\Accounts\\"+root.service;
   root.account=optionalText(HKEY_CURRENT_USER,accountKey,L"UserEmail");if(root.account.empty())root.account=optionalText(HKEY_CURRENT_USER,accountKey,L"DisplayName");
  }
  result.push_back(root);
 }
 complete=false;issue="Registry subkey limit 8192 reached";return result;
}
std::string stateName(int state) {
 static const char* names[]={"InSync","Syncing","Paused","Error","Warning","Offline"};
 return state>=0 && state<6?names[state]:"Unknown";
}
void emitRoot(Root const& root,std::string blocked,std::string const& type="Root") {
 std::string query=blocked,detail,hresult;bool hasState=false;int raw=0;std::wstring label,message,actionLabel,actionDescription;
 bool quota=false;uint64_t used=0,total=0;std::wstring quotaLabel;std::string quotaStatus="Unavailable";
 if(blocked.empty()) {
  try {
   // Same OneDrive factory CLSID as ODSyncUtil; interfaces/layouts come from pinned Windows SDK, not a copied legacy header.
   const GUID clsid={0x0827d883,0x485c,0x4d62,{0xba,0x2c,0xa3,0x32,0xdb,0xf3,0xd4,0xb0}};
   auto factory=winrt::create_instance<IStorageProviderStatusUISourceFactory>(clsid,CLSCTX_LOCAL_SERVER);
   auto source=factory.GetStatusUISource(root.id);if(!source)throw winrt::hresult_error(E_POINTER);
   auto status=source.GetStatusUI();if(!status)throw winrt::hresult_error(E_POINTER);
   raw=static_cast<int>(status.ProviderState());hasState=true;query="Success";
   try{label=status.ProviderStateLabel();auto more=status.MoreInfoUI();if(more)message=more.Message();auto command=status.SyncStatusCommand();if(command){actionLabel=command.Label();actionDescription=command.Description();}}
   catch(winrt::hresult_error const& ex){detail="Status detail unavailable "+code(ex.code());}
   try{auto q=status.QuotaUI();if(q){used=q.QuotaUsedInBytes();total=q.QuotaTotalInBytes();quotaLabel=q.QuotaUsedLabel();quota=true;quotaStatus="Available";}}
   catch(winrt::hresult_error const& ex){quotaStatus="Failed "+code(ex.code());}
  }catch(winrt::hresult_error const& ex){hasState=false;hresult=code(ex.code());query=(ex.code()==E_NOINTERFACE || ex.code()==REGDB_E_CLASSNOTREG)?"APIUnavailable":"QueryFailed";}
 }
 const bool truncated=root.id.size()>4096 || root.path.size()>4096 || root.account.size()>4096 || root.library.size()>4096 || root.service.size()>4096 || label.size()>4096 || message.size()>4096 || actionLabel.size()>4096 || actionDescription.size()>4096 || quotaLabel.size()>4096;
 std::cout<<"{\"Type\":\""<<type<<"\",\"RootId\":"<<quote(root.id)<<",\"Account\":"<<quote(root.account)<<",\"Library\":"<<quote(root.library)<<",\"Service\":"<<quote(root.service)<<",\"LocalPath\":"<<quote(root.path)
 <<",\"Truncated\":"<<(truncated?"true":"false")<<",\"QueryStatus\":\""<<query<<"\",\"RawState\":"<<(hasState?std::to_string(raw):"null")<<",\"NativeState\":\""<<(hasState?stateName(raw):"Unavailable")<<"\",\"StatusLabel\":"<<quote(label)<<",\"Message\":"<<quote(message)
 <<",\"ActionLabel\":"<<quote(actionLabel)<<",\"ActionDescription\":"<<quote(actionDescription)<<",\"HResult\":\""<<hresult<<"\",\"Detail\":\""<<detail<<"\",\"MetadataError\":\""<<root.metadataError<<"\",\"QuotaStatus\":\""<<quotaStatus<<"\",\"QuotaUsed\":"<<(quota?std::to_string(used):"null")<<",\"QuotaTotal\":"<<(quota?std::to_string(total):"null")<<",\"QuotaLabel\":"<<quote(quotaLabel)<<"}"<<std::endl;
}
int wmain(int argc,wchar_t** argv) {
 SetErrorMode(SEM_FAILCRITICALERRORS|SEM_NOGPFAULTERRORBOX|SEM_NOOPENFILEERRORBOX);
 if(argc==2 && wcscmp(argv[1],L"--self-test")==0){
  for(int n=0;n<6;n++)if(stateName(n)=="Unknown")return 1;
  if(stateName(4)!="Warning" || stateName(5)!="Offline" || stateName(99)!="Unknown")return 1;
  std::cout<<"{\"Version\":\""<<Version<<"\",\"SelfTest\":true}"<<std::endl;return 0;
 }
 if(argc!=2 || wcscmp(argv[1],L"--collect")!=0)return 2;
 try {
  const auto sid=tokenSid(GetCurrentProcess());const auto name=currentName();DWORD session=0;ProcessIdToSessionId(GetCurrentProcessId(),&session);
  const auto domain=sessionText(session,WTSDomainName),user=sessionText(session,WTSUserName);const auto sessionUser=domain.empty()?user:(domain+L"\\"+user);
  const bool correct=sid!=L"S-1-5-18" && session!=0 && !name.empty() && !user.empty() && _wcsicmp(name.c_str(),sessionUser.c_str())==0;
  const auto client=clients(sid,session);const DWORD build=osBuild();bool complete=true;std::string issue;const auto items=roots(sid,complete,issue);
  std::string blocked=!correct?"WrongUserContext":(build<23504?"UnsupportedWindows":(client.status=="Running"?"":"Client"+client.status));
  std::cout<<"{\"Type\":\"Header\",\"Schema\":1,\"Version\":\""<<Version<<"\",\"Sid\":"<<quote(sid)<<",\"User\":"<<quote(name)<<",\"SessionId\":"<<session<<",\"SessionUser\":"<<quote(sessionUser)<<",\"ContextVerified\":"<<(correct?"true":"false")<<",\"WindowsBuild\":"<<build<<",\"ClientStatus\":\""<<client.status<<"\",\"ClientProcesses\":"<<client.json<<",\"RootCount\":"<<items.size()<<",\"InventoryComplete\":"<<(complete?"true":"false")<<",\"InventoryError\":\""<<issue<<"\",\"ApiGate\":\""<<(blocked.empty()?"ProbeRequired":blocked)<<"\"}"<<std::endl;
  for(auto const& root:items)emitRoot(root,"NotQueried","Inventory");
  std::string initError;
  if(blocked.empty()){try{winrt::init_apartment(winrt::apartment_type::single_threaded);}catch(winrt::hresult_error const& ex){blocked="APIUnavailable";initError=code(ex.code());}}
  for(auto const& root:items)emitRoot(root,blocked);
  std::cout<<"{\"Type\":\"End\",\"RootCount\":"<<items.size()<<",\"InitializationError\":\""<<initError<<"\"}"<<std::endl;return 0;
 }catch(winrt::hresult_error const& ex){std::cerr<<"Collector failure "<<code(ex.code())<<std::endl;return 3;}
 catch(...){std::cerr<<"Collector failure (unexpected exception)"<<std::endl;return 4;}
}
