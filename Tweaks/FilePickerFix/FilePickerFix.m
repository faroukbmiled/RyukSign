//
//  FilePickerFix.m
//  RyukSign
//
//  Created by Ryuk
//
//  force the picker into copy mode and relocate anything that still lands outside
//  the sandbox before the app sees it
//

#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import <objc/message.h>

static const void *kOriginalPickURLs = &kOriginalPickURLs;
static const void *kOriginalPickURL = &kOriginalPickURL;

static NSURL *RSFRelocate(NSURL *url) {
	if (!url.isFileURL) return url;
	// Compare symlink-resolved paths: the same container shows up as
	// both /var/... and /private/var/..., and a plain prefix check
	// would copy files that are already inside the sandbox.
	NSString *path = url.path.stringByResolvingSymlinksInPath;
	NSString *home = NSHomeDirectory().stringByResolvingSymlinksInPath;
	if ([path hasPrefix:[home stringByAppendingString:@"/"]]) return url;

	BOOL scoped = [url startAccessingSecurityScopedResource];

	NSString *directory = [NSTemporaryDirectory() stringByAppendingPathComponent:
		[@"FilePickerFix" stringByAppendingPathComponent:NSUUID.UUID.UUIDString]];
	NSString *name = url.lastPathComponent.length ? url.lastPathComponent : @"PickedFile";
	NSURL *destination = [NSURL fileURLWithPath:[directory stringByAppendingPathComponent:name]];

	NSFileManager *manager = NSFileManager.defaultManager;
	NSError *error = nil;
	BOOL copied = [manager createDirectoryAtPath:directory withIntermediateDirectories:YES attributes:nil error:&error]
		&& [manager copyItemAtURL:url toURL:destination error:&error];

	if (scoped) [url stopAccessingSecurityScopedResource];

	if (!copied) {
		NSLog(@"[FilePickerFix] could not copy %@: %@", url.lastPathComponent, error.localizedDescription);
		return url;
	}
	return destination;
}

static IMP RSFOriginal(id delegate, const void *key) {
	for (Class cls = object_getClass(delegate); cls; cls = class_getSuperclass(cls)) {
		NSValue *stored = objc_getAssociatedObject(cls, key);
		if (stored) return stored.pointerValue;
	}
	return NULL;
}

static void RSFPickedURLs(id self, SEL _cmd, id picker, NSArray<NSURL *> *urls) {
	IMP original = RSFOriginal(self, kOriginalPickURLs);
	if (!original) return;

	NSMutableArray<NSURL *> *relocated = [NSMutableArray arrayWithCapacity:urls.count];
	for (NSURL *url in urls) [relocated addObject:RSFRelocate(url)];

	((void (*)(id, SEL, id, id))original)(self, _cmd, picker, relocated);
}

static void RSFPickedURL(id self, SEL _cmd, id picker, NSURL *url) {
	IMP original = RSFOriginal(self, kOriginalPickURL);
	if (!original) return;

	((void (*)(id, SEL, id, id))original)(self, _cmd, picker, RSFRelocate(url));
}

/// Set on the delegate's own class, so siblings that inherit it keep their original
static void RSFPatchDelegate(Class cls, SEL selector, IMP replacement, const void *key) {
	Method existing = class_getInstanceMethod(cls, selector);
	if (!existing || method_getImplementation(existing) == replacement) return;

	IMP previous = class_replaceMethod(cls, selector, replacement, method_getTypeEncoding(existing));
	if (!previous) previous = method_getImplementation(existing);

	objc_setAssociatedObject(cls, key, [NSValue valueWithPointer:previous], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

static void (*RSFOriginalSetDelegate)(id, SEL, id);

static void RSFSetDelegate(id self, SEL _cmd, id delegate) {
	if (delegate) {
		Class cls = object_getClass(delegate);
		RSFPatchDelegate(cls, @selector(documentPicker:didPickDocumentsAtURLs:), (IMP)RSFPickedURLs, kOriginalPickURLs);
		RSFPatchDelegate(cls, @selector(documentPicker:didPickDocumentAtURL:), (IMP)RSFPickedURL, kOriginalPickURL);
	}
	RSFOriginalSetDelegate(self, _cmd, delegate);
}

static id (*RSFOriginalInitWithTypes)(id, SEL, NSArray *, NSInteger);

static id RSFInitWithTypes(id self, SEL _cmd, NSArray *types, NSInteger mode) {
	if (mode == UIDocumentPickerModeOpen) mode = UIDocumentPickerModeImport;
	return RSFOriginalInitWithTypes(self, _cmd, types, mode);
}

static id (*RSFOriginalInitForOpening)(id, SEL, NSArray *, BOOL);

static id RSFInitForOpening(id self, SEL _cmd, NSArray *types, BOOL asCopy) {
	return RSFOriginalInitForOpening(self, _cmd, types, YES);
}

static id RSFInitForOpeningTypes(id self, SEL _cmd, NSArray *types) {
	// The one-argument initializer defaults to asCopy:NO. Route it
	// through the asCopy initializer (itself swizzled to force YES)
	// instead of trusting it to funnel there on every iOS version.
	return ((id (*)(id, SEL, NSArray *, BOOL))objc_msgSend)(
		self, @selector(initForOpeningContentTypes:asCopy:), types, YES);
}

static void RSFSwizzle(Class cls, SEL selector, IMP replacement, IMP *original) {
	Method method = class_getInstanceMethod(cls, selector);
	if (!method) return;
	*original = method_setImplementation(method, replacement);
}

__attribute__((constructor))
static void RSFInstall(void) {
	Class picker = UIDocumentPickerViewController.class;
	RSFSwizzle(picker, @selector(initWithDocumentTypes:inMode:), (IMP)RSFInitWithTypes, (IMP *)&RSFOriginalInitWithTypes);
	RSFSwizzle(picker, @selector(initForOpeningContentTypes:asCopy:), (IMP)RSFInitForOpening, (IMP *)&RSFOriginalInitForOpening);
	IMP unused = NULL;
	RSFSwizzle(picker, @selector(initForOpeningContentTypes:), (IMP)RSFInitForOpeningTypes, &unused);
	RSFSwizzle(picker, @selector(setDelegate:), (IMP)RSFSetDelegate, (IMP *)&RSFOriginalSetDelegate);
}
