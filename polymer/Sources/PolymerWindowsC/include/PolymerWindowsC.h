// The Windows SDK headers the WinSDK Swift module leaves out (WASAPI and MMDevice).
// Used only by PolymerPlatformWindows; empty on other OSes. WinSock2.h and ShlObj.h
// come first: they are the WinSDK submodules that own RECT and IPropertyStore, which
// the audio headers need visible.
#ifndef POLYMER_WINDOWS_C_H
#define POLYMER_WINDOWS_C_H
#ifdef _WIN32
#include <WinSock2.h>
#include <windows.h>
#include <ShlObj.h>
#include <mmdeviceapi.h>
#include <audioclient.h>
#include <functiondiscoverykeys_devpkey.h>
#endif
#endif
