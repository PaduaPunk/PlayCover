// TEST ONLY; never an input to Compatibility/build.sh.
#import "UIKit/UIKit.h"
@implementation UIColor {
    CGColorRef _color;
}
+ (instancetype)blackColor {
    static UIColor *value;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ value = [self new]; value->_color = CGColorCreateGenericRGB(0, 0, 0, 1); });
    return value;
}
- (CGColorRef)CGColor { return _color; }
- (void)dealloc { if (_color != NULL) CGColorRelease(_color); }
@end
@implementation NSValue (PCOfflineGeometry)
+ (instancetype)valueWithCGRect:(CGRect)rect { return [self valueWithBytes:&rect objCType:@encode(CGRect)]; }
- (CGRect)CGRectValue { CGRect rect; [self getValue:&rect size:sizeof(rect)]; return rect; }
@end
