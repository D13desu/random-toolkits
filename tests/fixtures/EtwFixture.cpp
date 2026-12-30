// CI-only synthetic workload: touches only files below the chosen owned test directory.
#include <windows.h>
#include <string>
int wmain(int argc,wchar_t** argv){if(argc<2||argc>3)return 2;bool busy=argc==3&&std::wstring(argv[2])==L"--busy";for(unsigned i=0;i<(busy?60000u:600u);++i){std::wstring path=std::wstring(argv[1])+L"\\etw-fixture-"+std::to_wstring(i)+L".tmp";HANDLE file=CreateFileW(path.c_str(),GENERIC_READ|GENERIC_WRITE,FILE_SHARE_READ|FILE_SHARE_WRITE,nullptr,CREATE_NEW,FILE_ATTRIBUTE_TEMPORARY,nullptr);if(file!=INVALID_HANDLE_VALUE){DWORD n=0;char data[64]={};WriteFile(file,data,sizeof(data),&n,nullptr);SetFilePointer(file,0,nullptr,FILE_BEGIN);ReadFile(file,data,sizeof(data),&n,nullptr);CloseHandle(file);DeleteFileW(path.c_str());}Sleep(busy?1:50);}return 0;}
