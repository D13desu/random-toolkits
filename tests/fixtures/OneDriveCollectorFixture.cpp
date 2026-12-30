// CI-only adversarial process fixture; never shipped with the native helper.
#include <windows.h>
#include <iostream>
#include <fstream>
#include <string>
int main(){char mode[64]={};GetEnvironmentVariableA("TOOLKIT_ONEDRIVE_FIXTURE",mode,64);std::string value(mode);
 if(value=="timeout"){char pidFile[32768]={};if(GetEnvironmentVariableA("TOOLKIT_ONEDRIVE_PIDFILE",pidFile,32768)){std::ofstream f(pidFile);f<<GetCurrentProcessId();}std::cout<<"{\"Type\":\"Header\"}"<<std::endl;Sleep(10000);return 0;}
 if(value=="crash")return 9;
 if(value=="overflow"){for(int i=0;i<5000;i++)std::cout<<std::string(4096,'x');return 0;}
 if(value=="stderr"){std::cerr<<std::string(20000,'e');return 0;}
 std::cout<<"malformed fixture output"<<std::endl;return 0;
}
