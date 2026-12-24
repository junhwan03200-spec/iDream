#import <Foundation/Foundation.h>

@interface NativeTouchAutoLoader : NSObject
+ (void)loadBridge;
@end

@interface NativeTouchObjCTrigger : NSObject
@end

@implementation NativeTouchObjCTrigger
+ (void)load {
    [NativeTouchAutoLoader loadBridge];
}
@end
