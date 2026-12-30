//
//  Guard.h
//  RyukSign
//
//  Created by Ryuk
//

#ifndef Guard_h
#define Guard_h

#include <stdbool.h>
#include <objc/runtime.h>
#include <os/log.h>

#define DYLD_INTERPOSE(_replacement, _replacee) \
	__attribute__((used)) static struct { const void *replacement; const void *replacee; } \
	_interpose_##_replacee __attribute__((section("__DATA,__interpose"))) = \
	{ (const void *)(unsigned long)&_replacement, (const void *)(unsigned long)&_replacee };

/// Missing on some iOS versions, a strong import would crash the app at launch
#define RSB_PRIVATE extern __attribute__((weak_import))

#define RSBLog(format, ...) os_log_error(OS_LOG_DEFAULT, "[SandboxEscapeBlock] " format, ##__VA_ARGS__)

#define RSBCaller() RSBStrip(__builtin_return_address(0))

const void *RSBStrip(const void *address);

/// Caller is the app or a bundled library, not the OS
bool RSBIsAppCode(const void *address);

int RSBRefuse(void);

/// System libraries call each other directly on devices, interposing only sees the app's own calls
IMP RSBHook(const char *cls, SEL selector, IMP replacement);

/// Only a kernel address leak needs apps to write this one themselves
bool RSBIsLeakAttribute(const char *name);

/// `/private/var` and `/var` are the same place
const char *RSBSkipPrivate(const char *path);

#endif
