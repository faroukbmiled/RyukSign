//
//  IconCatalog.m
//  RyukSign
//
//  Created by Ryuk
//

#import "IconCatalog.h"
#import <dlfcn.h>

@interface CUINamedImage : NSObject
- (CGImageRef)image;
@end

@interface CUICatalog : NSObject
- (instancetype)initWithURL:(NSURL *)url error:(NSError **)error;
- (NSArray<NSString *> *)allImageNames;
- (CUINamedImage *)imageWithName:(NSString *)name scaleFactor:(double)scale;
- (CUINamedImage *)iconImageWithName:(NSString *)name
						 scaleFactor:(double)scale
						 deviceIdiom:(NSInteger)idiom
					   deviceSubtype:(NSUInteger)subtype
						displayGamut:(NSUInteger)gamut
					 layoutDirection:(NSInteger)direction
				 sizeClassHorizontal:(NSInteger)horizontal
				   sizeClassVertical:(NSInteger)vertical
						 desiredSize:(CGSize)size
					  appearanceName:(NSString *)appearance;
@end

@implementation IconCatalog {
	CUICatalog *_catalog;
}

- (instancetype)initWithAppURL:(NSURL *)url {
	return [self initWithCatalogURL:[url URLByAppendingPathComponent:@"Assets.car"]];
}

- (instancetype)initWithCatalogURL:(NSURL *)assets {
	static Class catalogClass;
	static dispatch_once_t once;
	dispatch_once(&once, ^{
		dlopen("/System/Library/PrivateFrameworks/CoreUI.framework/CoreUI", RTLD_LAZY);
		Class class = NSClassFromString(@"CUICatalog");
		SEL icon = @selector(iconImageWithName:scaleFactor:deviceIdiom:deviceSubtype:displayGamut:layoutDirection:sizeClassHorizontal:sizeClassVertical:desiredSize:appearanceName:);
		if ([class instancesRespondToSelector:icon]) catalogClass = class;
	});

	if (!(self = [super init])) return nil;
	if (![assets checkResourceIsReachableAndReturnError:nil]) return nil;
	_catalog = [[catalogClass alloc] initWithURL:assets error:nil];
	return _catalog ? self : nil;
}

- (UIImage *)iconNamed:(NSString *)name dark:(BOOL)dark {
	// iPad only apps carry no iPhone icons
	return [self _iconNamed:name dark:dark idiom:1] ?: [self _iconNamed:name dark:dark idiom:2];
}

- (NSArray<NSString *> *)imageNames {
	if (![_catalog respondsToSelector:@selector(allImageNames)]) return @[];
	NSSet *names = [NSSet setWithArray:[_catalog allImageNames]];
	// Colors are listed too
	NSPredicate *hasImage = [NSPredicate predicateWithBlock:^BOOL(NSString *name, id bindings) {
		@autoreleasepool { return [self imageNamed:name] != nil; }
	}];
	return [[names.allObjects filteredArrayUsingPredicate:hasImage] sortedArrayUsingSelector:@selector(localizedStandardCompare:)];
}

- (UIImage *)imageNamed:(NSString *)name {
	if (![_catalog respondsToSelector:@selector(imageWithName:scaleFactor:)]) return nil;
	return [self _image:[_catalog imageWithName:name scaleFactor:3]] ?: [self iconNamed:name dark:NO];
}

- (UIImage *)_iconNamed:(NSString *)name dark:(BOOL)dark idiom:(NSInteger)idiom {
	return [self _image:[_catalog iconImageWithName:name
										  scaleFactor:1
										  deviceIdiom:idiom
										deviceSubtype:0
										 displayGamut:0
									  layoutDirection:0
								  sizeClassHorizontal:0
									sizeClassVertical:0
										  desiredSize:CGSizeMake(1024, 1024)
									   appearanceName:dark ? @"UIAppearanceDark" : nil]];
}

- (UIImage *)_image:(CUINamedImage *)named {
	__attribute__((objc_precise_lifetime)) CUINamedImage *icon = named;
	if (![icon respondsToSelector:@selector(image)]) return nil;
	CGImageRef image = icon.image;
	return image ? [UIImage imageWithCGImage:image] : nil;
}

@end
