@echo off
call "C:\Program Files (x86)\Microsoft Visual Studio\2022\BuildTools\VC\Auxiliary\Build\vcvars64.bat" >nul
cl /nologo /std:c++20 /O2 /EHsc /W4 /WX /MT /LD /I"%VISE_SDK%\include" camera_unlock_hook.cpp /Fe:camera_unlock_hook.asi /link /NOLOGO
