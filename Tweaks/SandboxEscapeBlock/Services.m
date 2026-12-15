//
//  Services.m
//  RyukSign
//
//  Created by Ryuk
//
//  daemons with escape bugs any app can reach
//

#include "Guard.h"

#include <mach/mach.h>
#include <string.h>
#include <xpc/xpc.h>

#define BOOTSTRAP_UNKNOWN_SERVICE 1102

// SDK marks it unavailable on iOS but it ships
extern xpc_connection_t RSBMachService(const char *name, dispatch_queue_t queue, uint64_t flags) __asm__("_xpc_connection_create_mach_service");
extern kern_return_t bootstrap_look_up(mach_port_t bp, const char *name, mach_port_t *sp);
extern kern_return_t bootstrap_look_up2(mach_port_t bp, const char *name, mach_port_t *sp, pid_t pid, uint64_t flags);
extern kern_return_t bootstrap_look_up3(mach_port_t bp, const char *name, mach_port_t *sp, pid_t pid, const void *instance, uint64_t flags);

static const char *const kBlockedServices[] = {
	"com.apple.siri.VoiceShortcuts.xpc", // hotd0g
};

static bool RSBServiceBlocked(const char *name) {
	if (!name) return false;
	for (size_t i = 0; i < sizeof(kBlockedServices) / sizeof(*kBlockedServices); i++) {
		if (strcmp(name, kBlockedServices[i]) == 0) {
			RSBLog("refused service %{public}s", name);
			return true;
		}
	}
	return false;
}

static xpc_connection_t RSBCreateMachService(const char *name, dispatch_queue_t queue, uint64_t flags) {
	return RSBMachService(RSBServiceBlocked(name) ? "com.ryuksign.blocked" : name, queue, flags);
}

static kern_return_t RSBLookUp(mach_port_t bp, const char *name, mach_port_t *sp) {
	if (RSBServiceBlocked(name)) return BOOTSTRAP_UNKNOWN_SERVICE;
	return bootstrap_look_up(bp, name, sp);
}

static kern_return_t RSBLookUp2(mach_port_t bp, const char *name, mach_port_t *sp, pid_t pid, uint64_t flags) {
	if (RSBServiceBlocked(name)) return BOOTSTRAP_UNKNOWN_SERVICE;
	return bootstrap_look_up2(bp, name, sp, pid, flags);
}

static kern_return_t RSBLookUp3(mach_port_t bp, const char *name, mach_port_t *sp, pid_t pid, const void *instance, uint64_t flags) {
	if (RSBServiceBlocked(name)) return BOOTSTRAP_UNKNOWN_SERVICE;
	return bootstrap_look_up3(bp, name, sp, pid, instance, flags);
}

DYLD_INTERPOSE(RSBCreateMachService, RSBMachService)
DYLD_INTERPOSE(RSBLookUp, bootstrap_look_up)
DYLD_INTERPOSE(RSBLookUp2, bootstrap_look_up2)
DYLD_INTERPOSE(RSBLookUp3, bootstrap_look_up3)
