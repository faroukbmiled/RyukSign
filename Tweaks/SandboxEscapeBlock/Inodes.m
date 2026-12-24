//
//  Inodes.m
//  RyukSign
//
//  Created by Ryuk
//
//  pathleak: inode lookups naming other apps' containers
//

#include "Guard.h"

#include <dispatch/dispatch.h>
#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <mach-o/dyld.h>
#include <stdlib.h>
#include <string.h>
#include <sys/fsgetpath.h>
#include <sys/mount.h>
#include <unistd.h>

RSB_PRIVATE ssize_t fsgetpath_ext(char *buf, size_t size, fsid_t *fsid, uint64_t objid, uint32_t options);
RSB_PRIVATE int openbyid_np(fsid_t *fsid, fsobj_id_t *objid, int flags);

static const char *const kContainerMarkers[] = {
	"/Containers/Data/Application/",
	"/Containers/Data/PluginKitPlugin/",
	"/Containers/Shared/AppGroup/",
	"/containers/Bundle/Application/",
};

/// Length of the container root `path` is in, 0 if none
static size_t RSBContainerRoot(const char *path) {
	for (size_t i = 0; i < sizeof(kContainerMarkers) / sizeof(*kContainerMarkers); i++) {
		const char *marker = strstr(path, kContainerMarkers[i]);
		if (!marker) continue;
		const char *uuid = marker + strlen(kContainerMarkers[i]);
		const char *end = strchr(uuid, '/');
		return end ? (size_t)(end - path) : strlen(path);
	}
	return 0;
}

static bool RSBSameRoot(const char *path, size_t length, const char *own) {
	if (!own) return false;
	size_t ownLength = RSBContainerRoot(own);
	return ownLength == length && strncmp(path, own, length) == 0;
}

static bool RSBForeign(const char *raw) {
	const char *path = RSBSkipPrivate(raw);
	size_t length = RSBContainerRoot(path);
	if (!length) return false;

	static char home[PATH_MAX], bundle[PATH_MAX];
	static dispatch_once_t once;
	dispatch_once(&once, ^{
		const char *env = getenv("HOME");
		if (env) strlcpy(home, RSBSkipPrivate(env), sizeof(home));
		const char *image = _dyld_get_image_name(0);
		if (image) strlcpy(bundle, RSBSkipPrivate(image), sizeof(bundle));
	});

	if (RSBSameRoot(path, length, home) || RSBSameRoot(path, length, bundle)) return false;

	// Own groups are readable, others aren't
	if (strstr(path, "/Containers/Shared/AppGroup/")) {
		char root[PATH_MAX];
		snprintf(root, sizeof(root), "/private%.*s", (int)length, path);
		if (access(root, R_OK) == 0) return false;
	}

	RSBLog("hid inode path %{public}s", raw);
	return true;
}

static ssize_t RSBHide(char *buf, size_t size) {
	if (size) buf[0] = '\0';
	errno = ENOENT;
	return -1;
}

static ssize_t RSBFsGetPath(char *buf, size_t size, fsid_t *fsid, uint64_t objid) {
	const void *caller = RSBCaller();
	ssize_t length = fsgetpath(buf, size, fsid, objid);
	if (length > 0 && RSBIsAppCode(caller) && RSBForeign(buf)) return RSBHide(buf, size);
	return length;
}

static ssize_t RSBFsGetPathExt(char *buf, size_t size, fsid_t *fsid, uint64_t objid, uint32_t options) {
	const void *caller = RSBCaller();
	ssize_t length = fsgetpath_ext(buf, size, fsid, objid, options);
	if (length > 0 && RSBIsAppCode(caller) && RSBForeign(buf)) return RSBHide(buf, size);
	return length;
}

static int RSBOpenById(fsid_t *fsid, fsobj_id_t *objid, int flags) {
	const void *caller = RSBCaller();
	int fd = openbyid_np(fsid, objid, flags);
	if (fd < 0 || !RSBIsAppCode(caller)) return fd;

	char path[PATH_MAX];
	if (fcntl(fd, F_GETPATH, path) == 0 && RSBForeign(path)) {
		close(fd);
		errno = ENOENT;
		return -1;
	}
	return fd;
}

DYLD_INTERPOSE(RSBFsGetPath, fsgetpath)
DYLD_INTERPOSE(RSBFsGetPathExt, fsgetpath_ext)
DYLD_INTERPOSE(RSBOpenById, openbyid_np)
