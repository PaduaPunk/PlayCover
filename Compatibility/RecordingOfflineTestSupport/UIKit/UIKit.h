// TEST ONLY: the offline composition algorithm needs only a black CGColor and
// NSValue CGRect boxing from UIKit. This bridge lets the identical production
// .m run against native macOS codecs without creating any application UI.
#import <Foundation/Foundation.h>
#import <CoreGraphics/CoreGraphics.h>
@interface UIColor : NSObject
@property(nonatomic, readonly) CGColorRef CGColor;
+ (instancetype)blackColor;
@end
@interface NSValue (PCOfflineGeometry)
@property(nonatomic, readonly) CGRect CGRectValue;
+ (instancetype)valueWithCGRect:(CGRect)rect;
@end
