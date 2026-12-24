//
//  IconCatalog.h
//  RyukSign
//
//  Created by Ryuk
//

@import UIKit;

NS_ASSUME_NONNULL_BEGIN

/// UIImage(named:in:) throws on layered iOS 26 icons, and catching that leaves a UIKit lock held
@interface IconCatalog : NSObject
- (nullable instancetype)initWithAppURL:(NSURL *)url;
- (nullable UIImage *)iconNamed:(NSString *)name dark:(BOOL)dark;
@end

NS_ASSUME_NONNULL_END
