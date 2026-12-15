//
//  Guard.m
//  RyukSign
//
//  Created by Ryuk
//

#include "Guard.h"

#include <errno.h>
#include <ptrauth.h>
#include <stddef.h>
#include <stdint.h>
#include <string.h>

extern const void *_dyld_get_shared_cache_range(size_t *length);

const void *RSBStrip(const void *address) {
	return ptrauth_strip(address, ptrauth_key_return_address);
}

bool RSBIsAppCode(const void *address) {
	size_t length = 0;
	const uint8_t *start = _dyld_get_shared_cache_range(&length);
	if (!start) return false;
	return (const uint8_t *)address < start || (const uint8_t *)address >= start + length;
}

const char *RSBSkipPrivate(const char *path) {
	return strncmp(path, "/private/", 9) == 0 ? path + 8 : path;
}

int RSBRefuse(void) {
	errno = EPERM;
	return -1;
}
