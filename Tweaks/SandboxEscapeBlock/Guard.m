//
//  Guard.m
//  RyukSign
//
//  Created by Ryuk
//

#include "Guard.h"

#include <dlfcn.h>
#include <errno.h>
#include <ptrauth.h>
#include <stddef.h>
#include <stdint.h>
#include <string.h>

extern const void *_dyld_get_shared_cache_range(size_t *length);

const void *RSBStrip(const void *address) {
	return ptrauth_strip(address, ptrauth_key_return_address);
}

// These call whatever function pointer the app hands them, so the app is the real caller
static const char *const kTrampolines[] = {
	"/libdispatch.dylib", "/libsystem_pthread.dylib", "/libsystem_c.dylib", "/libffi.dylib", "/libobjc.A.dylib",
};

static bool RSBIsTrampoline(const void *address) {
	Dl_info info;
	if (!dladdr(address, &info) || !info.dli_fname) return true;
	const char *name = strrchr(info.dli_fname, '/');
	for (size_t i = 0; name && i < sizeof(kTrampolines) / sizeof(*kTrampolines); i++) {
		if (strcmp(name, kTrampolines[i]) == 0) return true;
	}
	return false;
}

bool RSBIsAppCode(const void *address) {
	size_t length = 0;
	const uint8_t *start = _dyld_get_shared_cache_range(&length);
	if (!start) return false;
	if ((const uint8_t *)address < start || (const uint8_t *)address >= start + length) return true;
	return RSBIsTrampoline(address);
}

const char *RSBSkipPrivate(const char *path) {
	return strncmp(path, "/private/", 9) == 0 ? path + 8 : path;
}

IMP RSBHook(const char *cls, SEL selector, IMP replacement) {
	Method method = class_getInstanceMethod(objc_getClass(cls), selector);
	return method ? method_setImplementation(method, replacement) : NULL;
}

int RSBRefuse(void) {
	errno = EPERM;
	return -1;
}
