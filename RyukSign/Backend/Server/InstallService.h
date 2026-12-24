//
//  InstallService.h
//  RyukSign
//
//  Created by Ryuk
//

#if __has_include("InstallServiceConfig.h")
#include "InstallServiceConfig.h"
#else
static inline int InstallServiceConfig(unsigned char *out) { return 0; }
#endif
