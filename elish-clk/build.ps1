# elishclk: legacy boot-start helper (CPU cluster + L3 EPSS perf states), ARM64.
#   powershell -File work\elish-usbfix\build.ps1
param([string]$Out = "$PSScriptRoot\out")
$ErrorActionPreference = 'Stop'

$ver = '10.0.26100.6584'
$kit = '10.0.26100.0'
$nuget = (Resolve-Path "$PSScriptRoot\..\wdk-nuget").Path
$wdk = "$nuget\microsoft.windows.wdk.arm64.$ver\c"
$sdk = "$nuget\microsoft.windows.sdk.cpp.$ver\c"
$vs = 'C:\Program Files (x86)\Microsoft Visual Studio\2022\BuildTools\VC\Tools\MSVC'
$msvc = (Get-ChildItem $vs -Directory | Sort-Object Name | Select-Object -Last 1).FullName
$bin = "$msvc\bin\Hostx64\arm64"

New-Item -ItemType Directory -Force "$Out\obj" | Out-Null
$inc = @("$wdk\Include\$kit\km", "$wdk\Include\$kit\km\crt", "$wdk\Include\$kit\shared", "$sdk\Include\$kit\shared")
$defs = @('_ARM64_', 'ARM64', '_WIN64', 'STD_CALL', 'CONDITION_HANDLING=1', 'NT_INST=0', 'WIN32=100',
    '_NT1X_=100', 'WINNT=1', '_WIN32_WINNT=0x0A00', 'WINVER=0x0A00', 'NTDDI_VERSION=0x0A000000',
    'POOL_NX_OPTIN=1', '_USE_DECLSPECS_FOR_SAL=1', 'DRIVER')
$clArgs = @('/nologo', '/c', '/kernel', '/Zi', '/W4', '/WX', '/O2', '/Oy-', '/GS-', '/Gy', '/GF', '/Zp8',
    '/Zc:wchar_t-', '/Zc:forScope', '/Zc:inline', '/fp:precise', '/Qspectre', '/wd4146', '/wd4214',
    '/wd4324', '/FS', "/Fd$Out\elishclk.pdb") + ($defs | ForEach-Object { "/D$_" }) + ($inc | ForEach-Object { "/I$_" })

$obj = "$Out\obj\clk.obj"
& "$bin\cl.exe" @clArgs "/Fo$obj" "$PSScriptRoot\src\clk.c"
if ($LASTEXITCODE -ne 0) { throw 'cl failed' }
$lib = "$wdk\Lib\$kit\km\arm64"
& "$bin\link.exe" /nologo /DRIVER /SUBSYSTEM:NATIVE,10.00 /ENTRY:DriverEntry /MACHINE:ARM64 `
    /NODEFAULTLIB /INCREMENTAL:NO /RELEASE /OPT:REF /OPT:ICF /DEBUG `
    /MERGE:_TEXT=.text /MERGE:_PAGE=PAGE /SECTION:INIT,d `
    /IGNORE:4198,4010,4037,4039,4065,4070,4078,4087,4089,4221,4108,4088,4218,4235 `
    "/LIBPATH:$lib" "/OUT:$Out\elishclk.sys" "/PDB:$Out\elishclk.pdb" `
    BufferOverflowFastFailK.lib ntoskrnl.lib hal.lib $obj
if ($LASTEXITCODE -ne 0) { throw 'link failed' }
$sign = "$sdk\bin\$kit\x64\signtool.exe"
& $sign sign /fd SHA256 /f "$PSScriptRoot\..\touch-driver\cert\elish-test.pfx" /p elish "$Out\elishclk.sys"
if ($LASTEXITCODE -ne 0) { throw 'sign failed' }
Get-FileHash "$Out\elishclk.sys" -Algorithm SHA256 | Select-Object Hash
(Get-Item "$Out\elishclk.sys").Length
