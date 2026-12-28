// What ReXGlue's source expects from Microsoft's compiler and llvm-mingw calls differently. Every file gets this header first.
#pragma once
#include <stdlib.h>  // before excrypt gives _byteswap_ulong another name
#ifdef __cplusplus
using _crt_signal_t = void(__cdecl*)(int);
#endif
