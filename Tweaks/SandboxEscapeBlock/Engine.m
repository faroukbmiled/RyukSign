//
//  Engine.m
//  RyukSign
//
//  Created by Ryuk
//

#import <Foundation/Foundation.h>

#include "Guard.h"

#include <IOKit/IOKitLib.h>
#include <dlfcn.h>
#include <string.h>
#include <sys/xattr.h>

typedef id (*RSBEngineCall)(id, SEL, uintptr_t, uintptr_t);

static const struct {
	const char *cls;
	const char *selector;
	bool isClassMethod;
} kEngineEntries[] = {
	{ "_ANEClient", "sharedConnection", true },
	{ "_ANEClient", "sharedPrivateConnection", true },
	{ "_ANEClient", "initWithRestrictedAccessAllowed:", false },
	{ "_ANEDaemonConnection", "daemonConnection", true },
	{ "_ANEDaemonConnection", "daemonConnectionRestricted", true },
	{ "_ANEDaemonConnection", "userDaemonConnection", true },
	{ "_ANEDaemonConnection", "initWithMachServiceName:restricted:", false },
	{ "_ANEInMemoryModel", "inMemoryModelWithDescriptor:", true },
	{ "_ANEInMemoryModel", "initWithDesctiptor:", false },
};

/// Core ML uses the same classes, so only calls from the app itself are refused
static bool RSBEngineDenied(const void *caller) {
	Dl_info info;
	// Key value coding and invocations call for the app
	bool isIndirect = dladdr(caller, &info) && info.dli_fname
		&& (strstr(info.dli_fname, "/CoreFoundation.framework/") || strstr(info.dli_fname, "/Foundation.framework/"));
	if (!isIndirect && !RSBIsAppCode(caller)) return false;
	RSBLog("refused Neural Engine access from app code");
	return true;
}

static void RSBGuardEngineEntry(const char *name, SEL selector, bool isClassMethod) {
	Class cls = objc_getClass(name);
	Method method = isClassMethod ? class_getClassMethod(cls, selector) : class_getInstanceMethod(cls, selector);
	if (!method) return;
	RSBEngineCall original = (RSBEngineCall)method_getImplementation(method);
	method_setImplementation(method, imp_implementationWithBlock(^id(id self, uintptr_t first, uintptr_t second) {
		return RSBEngineDenied(RSBCaller()) ? nil : original(self, selector, first, second);
	}));
}

/// Older versions don't have the bug and 27.3 fixed it
static bool RSBHasEngineBug(void) {
	if (@available(iOS 27.3, *)) return false;
	if (@available(iOS 27.0, *)) return true;
	return false;
}

__attribute__((constructor))
static void RSBGuardEngine(void) {
	// Loaded first, or the app could load it later without the hooks
	if (!RSBHasEngineBug() || !dlopen("/System/Library/PrivateFrameworks/AppleNeuralEngine.framework/AppleNeuralEngine", RTLD_LAZY)) return;
	for (size_t i = 0; i < sizeof(kEngineEntries) / sizeof(*kEngineEntries); i++) {
		RSBGuardEngineEntry(kEngineEntries[i].cls, sel_registerName(kEngineEntries[i].selector), kEngineEntries[i].isClassMethod);
	}
}

static kern_return_t RSBServiceOpen(io_service_t service, task_port_t task, uint32_t type, io_connect_t *connect) {
	io_name_t name = "";
	if (RSBIsAppCode(RSBCaller()) && IOObjectGetClass(service, name) == KERN_SUCCESS && strstr(name, "ANE")) {
		RSBLog("refused driver %{public}s", name);
		return kIOReturnNotPermitted;
	}
	return IOServiceOpen(service, task, type, connect);
}

// MARK: Address leak

bool RSBIsLeakAttribute(const char *name) {
	return name && strcmp(name, "com.apple.decmpfs") == 0;
}

static bool RSBAttributeDenied(const void *caller, const char *name) {
	if (!RSBIsLeakAttribute(name) || !RSBIsAppCode(caller)) return false;
	RSBLog("refused a hand made compressed file");
	return true;
}

static int RSBSetAttribute(const char *path, const char *name, const void *value, size_t size, uint32_t position, int options) {
	if (RSBAttributeDenied(RSBCaller(), name)) return RSBRefuse();
	return setxattr(path, name, value, size, position, options);
}

static int RSBFSetAttribute(int fd, const char *name, const void *value, size_t size, uint32_t position, int options) {
	if (RSBAttributeDenied(RSBCaller(), name)) return RSBRefuse();
	return fsetxattr(fd, name, value, size, position, options);
}

DYLD_INTERPOSE(RSBServiceOpen, IOServiceOpen)
DYLD_INTERPOSE(RSBSetAttribute, setxattr)
DYLD_INTERPOSE(RSBFSetAttribute, fsetxattr)
