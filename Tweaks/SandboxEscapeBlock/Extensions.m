//
//  Extensions.m
//  RyukSign
//
//  Created by Ryuk
//
//  every known escape ends with the app redeeming a token itself; only the OS may
//

#include "Guard.h"

#include <stdint.h>
#include <string.h>

RSB_PRIVATE int64_t sandbox_extension_consume(const char *token);
RSB_PRIVATE int sandbox_consume_extension(const char *a, void *b);
RSB_PRIVATE int sandbox_consume_fs_extension(const char *a, void *b);
RSB_PRIVATE int sandbox_consume_mach_extension(const char *a, void *b);
RSB_PRIVATE int __mac_syscall(const char *policy, int call, void *arg);
RSB_PRIVATE int __sandbox_ms(const char *policy, int call, void *arg);
RSB_PRIVATE int __sandbox_msp(const char *policy, int call, void *arg, void *extra);

static bool RSBDenied(const void *caller, const char *what) {
	if (!RSBIsAppCode(caller)) return false;
	RSBLog("refused %{public}s from app code", what);
	return true;
}

static bool RSBSandboxCall(const void *caller, const char *policy) {
	return policy && strcmp(policy, "Sandbox") == 0 && RSBDenied(caller, "sandbox syscall");
}

static int64_t RSBExtensionConsume(const char *token) {
	if (RSBDenied(RSBCaller(), "sandbox_extension_consume")) return RSBRefuse();
	return sandbox_extension_consume(token);
}

static int RSBConsumeExtension(const char *a, void *b) {
	if (RSBDenied(RSBCaller(), "sandbox_consume_extension")) return RSBRefuse();
	return sandbox_consume_extension(a, b);
}

static int RSBConsumeFSExtension(const char *a, void *b) {
	if (RSBDenied(RSBCaller(), "sandbox_consume_fs_extension")) return RSBRefuse();
	return sandbox_consume_fs_extension(a, b);
}

static int RSBConsumeMachExtension(const char *a, void *b) {
	if (RSBDenied(RSBCaller(), "sandbox_consume_mach_extension")) return RSBRefuse();
	return sandbox_consume_mach_extension(a, b);
}

static int RSBMacSyscall(const char *policy, int call, void *arg) {
	if (RSBSandboxCall(RSBCaller(), policy)) return RSBRefuse();
	return __mac_syscall(policy, call, arg);
}

static int RSBSandboxMS(const char *policy, int call, void *arg) {
	if (RSBSandboxCall(RSBCaller(), policy)) return RSBRefuse();
	return __sandbox_ms(policy, call, arg);
}

static int RSBSandboxMSP(const char *policy, int call, void *arg, void *extra) {
	if (RSBSandboxCall(RSBCaller(), policy)) return RSBRefuse();
	return __sandbox_msp(policy, call, arg, extra);
}

DYLD_INTERPOSE(RSBExtensionConsume, sandbox_extension_consume)
DYLD_INTERPOSE(RSBConsumeExtension, sandbox_consume_extension)
DYLD_INTERPOSE(RSBConsumeFSExtension, sandbox_consume_fs_extension)
DYLD_INTERPOSE(RSBConsumeMachExtension, sandbox_consume_mach_extension)
DYLD_INTERPOSE(RSBMacSyscall, __mac_syscall)
DYLD_INTERPOSE(RSBSandboxMS, __sandbox_ms)
DYLD_INTERPOSE(RSBSandboxMSP, __sandbox_msp)
