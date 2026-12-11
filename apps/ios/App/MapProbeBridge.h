#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

@interface MapProbeBridge : NSObject
+ (BOOL)isSDKAvailable;
+ (nullable UIView *)makeMapWithAPIKey:(NSString *)apiKey NS_SWIFT_NAME(makeMap(apiKey:));
@end

NS_ASSUME_NONNULL_END
