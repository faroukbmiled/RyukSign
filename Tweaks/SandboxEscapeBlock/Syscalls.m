//
//  Syscalls.m
//  RyukSign
//
//  Created by Ryuk
//
//  the same calls again, made by number through syscall()
//

#include "Guard.h"

#include <stdarg.h>
#include <stdint.h>
#include <string.h>
#include <sys/syscall.h>
#include <unistd.h>

#pragma clang diagnostic ignored "-Wdeprecated-declarations"

RSB_PRIVATE int64_t __syscall(int64_t number, ...);

static bool RSBRefusesCall(const void *caller, int64_t number, const uintptr_t *args) {
	bool blocked = number == SYS_fsgetpath || number == SYS_openbyid_np
		|| (number == SYS___mac_syscall && args[0] && strcmp((const char *)args[0], "Sandbox") == 0)
		|| ((number == SYS_setxattr || number == SYS_fsetxattr) && RSBIsLeakAttribute((const char *)args[1]));
	if (!blocked || !RSBIsAppCode(caller)) return false;
	RSBLog("refused syscall %lld from app code", number);
	return true;
}

#define RSBReadArguments(last, args) \
	uintptr_t args[8]; \
	va_list list; \
	va_start(list, last); \
	for (int i = 0; i < 8; i++) args[i] = va_arg(list, uintptr_t); \
	va_end(list);

static int RSBSyscall(int number, ...) {
	RSBReadArguments(number, a)
	if (RSBRefusesCall(RSBCaller(), number, a)) return RSBRefuse();
	return syscall(number, a[0], a[1], a[2], a[3], a[4], a[5], a[6], a[7]);
}

static int64_t RSBSyscall64(int64_t number, ...) {
	RSBReadArguments(number, a)
	if (RSBRefusesCall(RSBCaller(), number, a)) return RSBRefuse();
	return __syscall(number, a[0], a[1], a[2], a[3], a[4], a[5], a[6], a[7]);
}

DYLD_INTERPOSE(RSBSyscall, syscall)
DYLD_INTERPOSE(RSBSyscall64, __syscall)
