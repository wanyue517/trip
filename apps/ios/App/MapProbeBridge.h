#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

@interface MapProbeBridge : NSObject
+ (BOOL)isSDKAvailable;
+ (nullable UIView *)makeMapWithAPIKey:(NSString *)apiKey NS_SWIFT_NAME(makeMap(apiKey:));
+ (nullable UIView *)makeRouteMapWithAPIKey:(NSString *)apiKey
                                    stops:(NSArray<NSDictionary<NSString *, id> *> *)stops
                                    lines:(NSArray<NSDictionary<NSString *, id> *> *)lines
                                onFailure:(void (^ _Nullable)(void))onFailure
    NS_SWIFT_NAME(makeRouteMap(apiKey:stops:lines:onFailure:));
+ (void)selectStop:(NSInteger)index onMap:(UIView *)map NS_SWIFT_NAME(selectStop(_:on:));
@end

NS_ASSUME_NONNULL_END
