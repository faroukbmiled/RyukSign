//
//  Guard.h
//  RyukSign
//
//  Created by Ryuk
//

#ifndef Guard_h
#define Guard_h

#include <stdbool.h>
#include <os/log.h>

#define DYLD_INTERPOSE(_replacement, _replacee) \
	__attribute__((used)) static struct { const void *replacement; const void *replacee; } \
	_interpose_##_replacee __attribute__((section("__DATA,__interpose"))) = \
	{ (const void *)(unsigned long)&_replacement, (const void *)(unsigned long)&_replacee };

#define RSBLog(format, ...) os_log_error(OS_LOG_DEFAULT, "[SandboxEscapeBlock] " format, ##__VA_ARGS__)

#define RSBCaller() RSBStrip(__builtin_return_address(0))

const void *RSBStrip(const void *address);

/// Caller is the app or a bundled library, not the OS
bool RSBIsAppCode(const void *address);

int RSBRefuse(void);

/// `/private/var` and `/var` are the same place
const char *RSBSkipPrivate(const char *path);

#endif
