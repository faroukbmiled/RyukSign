//
//  Services.m
//  RyukSign
//
//  Created by Ryuk
//
//  daemons with escape bugs any app can reach
//

#import <Foundation/Foundation.h>

#include "Guard.h"

#include <mach/mach.h>
#include <string.h>
#include <xpc/xpc.h>

#define BOOTSTRAP_UNKNOWN_SERVICE 1102
#define RSB_DECOY_SERVICE "com.ryuksign.blocked"

// SDK marks it unavailable on iOS but it ships
RSB_PRIVATE xpc_connection_t RSBMachService(const char *name, dispatch_queue_t queue, uint64_t flags) __asm__("_xpc_connection_create_mach_service");
RSB_PRIVATE kern_return_t bootstrap_look_up(mach_port_t bp, const char *name, mach_port_t *sp);
RSB_PRIVATE kern_return_t bootstrap_look_up2(mach_port_t bp, const char *name, mach_port_t *sp, pid_t pid, uint64_t flags);
RSB_PRIVATE kern_return_t bootstrap_look_up3(mach_port_t bp, const char *name, mach_port_t *sp, pid_t pid, const void *instance, uint64_t flags);

static const struct {
	const char *name;
	bool allowsSystem;
} kBlockedServices[] = {
	{ "com.apple.siri.VoiceShortcuts.xpc", false }, // hotd0g
	{ "com.apple.appleneuralengine", true }, // Terminus
	{ "com.apple.appleneuralengine.private", true },
};

static bool RSBServiceBlocked(const char *name, const void *caller) {
	if (!name) return false;
	for (size_t i = 0; i < sizeof(kBlockedServices) / sizeof(*kBlockedServices); i++) {
		if (strcmp(name, kBlockedServices[i].name) == 0 && (!kBlockedServices[i].allowsSystem || RSBIsAppCode(caller))) {
			RSBLog("refused service %{public}s", name);
			return true;
		}
	}
	return false;
}

static xpc_connection_t RSBCreateMachService(const char *name, dispatch_queue_t queue, uint64_t flags) {
	return RSBMachService(RSBServiceBlocked(name, RSBCaller()) ? RSB_DECOY_SERVICE : name, queue, flags);
}

static kern_return_t RSBLookUp(mach_port_t bp, const char *name, mach_port_t *sp) {
	if (RSBServiceBlocked(name, RSBCaller())) return BOOTSTRAP_UNKNOWN_SERVICE;
	return bootstrap_look_up(bp, name, sp);
}

static kern_return_t RSBLookUp2(mach_port_t bp, const char *name, mach_port_t *sp, pid_t pid, uint64_t flags) {
	if (RSBServiceBlocked(name, RSBCaller())) return BOOTSTRAP_UNKNOWN_SERVICE;
	return bootstrap_look_up2(bp, name, sp, pid, flags);
}

static kern_return_t RSBLookUp3(mach_port_t bp, const char *name, mach_port_t *sp, pid_t pid, const void *instance, uint64_t flags) {
	if (RSBServiceBlocked(name, RSBCaller())) return BOOTSTRAP_UNKNOWN_SERVICE;
	return bootstrap_look_up3(bp, name, sp, pid, instance, flags);
}

static id (*RSBOriginalInit)(id, SEL, NSString *, NSUInteger);

static id RSBInitWithMachService(id self, SEL _cmd, NSString *name, NSUInteger options) {
	return RSBOriginalInit(self, _cmd, RSBServiceBlocked(name.UTF8String, RSBCaller()) ? @RSB_DECOY_SERVICE : name, options);
}

__attribute__((constructor))
static void RSBGuardConnections(void) {
	RSBOriginalInit = (void *)RSBHook("NSXPCConnection", @selector(initWithMachServiceName:options:), (IMP)RSBInitWithMachService);
}

DYLD_INTERPOSE(RSBCreateMachService, RSBMachService)
DYLD_INTERPOSE(RSBLookUp, bootstrap_look_up)
DYLD_INTERPOSE(RSBLookUp2, bootstrap_look_up2)
DYLD_INTERPOSE(RSBLookUp3, bootstrap_look_up3)
