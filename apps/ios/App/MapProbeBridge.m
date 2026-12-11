#import "MapProbeBridge.h"
#import <TargetConditionals.h>

#if !TARGET_OS_SIMULATOR && __has_include(<MAMapKit/MAMapKit.h>) && __has_include(<AMapFoundationKit/AMapFoundationKit.h>)
#define TRIP_HAS_AMAP 1
#import <AMapFoundationKit/AMapFoundationKit.h>
#import <MAMapKit/MAMapKit.h>

@interface TripMapProbeContainer : UIView <MAMapViewDelegate>
- (nullable instancetype)initWithMap;
@end

@implementation TripMapProbeContainer
- (nullable instancetype)initWithMap {
    self = [super initWithFrame:CGRectZero];
    if (!self) { return nil; }

    MAMapView *map = [[MAMapView alloc] initWithFrame:CGRectZero];
    if (!map) { return nil; }
    map.delegate = self;
    map.showsUserLocation = NO;
    map.translatesAutoresizingMaskIntoConstraints = NO;
    [self addSubview:map];
    [NSLayoutConstraint activateConstraints:@[
        [map.leadingAnchor constraintEqualToAnchor:self.leadingAnchor],
        [map.trailingAnchor constraintEqualToAnchor:self.trailingAnchor],
        [map.topAnchor constraintEqualToAnchor:self.topAnchor],
        [map.bottomAnchor constraintEqualToAnchor:self.bottomAnchor]
    ]];

    // Approximate fixture markers and a schematic line, in the SDK's GCJ-02 space.
    CLLocationCoordinate2D points[] = {
        CLLocationCoordinate2DMake(30.66, 104.06),
        CLLocationCoordinate2DMake(29.57, 103.76)
    };
    NSArray<NSString *> *names = @[@"成都 · 示例节点", @"乐山 · 示例节点"];
    for (NSUInteger i = 0; i < names.count; i++) {
        MAPointAnnotation *point = [[MAPointAnnotation alloc] init];
        point.coordinate = points[i];
        point.title = names[i];
        [map addAnnotation:point];
    }
    MAPolyline *line = [MAPolyline polylineWithCoordinates:points count:2];
    if (line) { [map addOverlay:line]; }
    [map setRegion:MACoordinateRegionMake(CLLocationCoordinate2DMake(30.12, 103.91),
                                         MACoordinateSpanMake(1.85, 1.25)) animated:NO];
    return self;
}

- (MAAnnotationView *)mapView:(MAMapView *)mapView viewForAnnotation:(id<MAAnnotation>)annotation {
    static NSString *identifier = @"trip-probe-pin";
    if (![annotation isKindOfClass:MAPointAnnotation.class]) { return nil; }
    MAAnnotationView *pin = [mapView dequeueReusableAnnotationViewWithIdentifier:identifier];
    if (!pin) { pin = [[MAPinAnnotationView alloc] initWithAnnotation:annotation reuseIdentifier:identifier]; }
    pin.annotation = annotation;
    pin.canShowCallout = YES;
    return pin;
}

- (MAOverlayRenderer *)mapView:(MAMapView *)mapView rendererForOverlay:(id<MAOverlay>)overlay {
    if (![overlay isKindOfClass:MAPolyline.class]) { return nil; }
    MAPolylineRenderer *renderer = [[MAPolylineRenderer alloc] initWithPolyline:(MAPolyline *)overlay];
    renderer.strokeColor = UIColor.systemBlueColor;
    renderer.lineWidth = 4;
    return renderer;
}
@end
#endif

#if defined(TRIP_REQUIRE_AMAP) && !TRIP_HAS_AMAP
#error "The selected archive requires the AMap iOS SDK and its headers."
#endif

@implementation MapProbeBridge
+ (BOOL)isSDKAvailable {
#if TRIP_HAS_AMAP
    return YES;
#else
    return NO;
#endif
}

+ (nullable UIView *)makeMapWithAPIKey:(NSString *)apiKey {
#if TRIP_HAS_AMAP
    [MAMapView updatePrivacyShow:AMapPrivacyShowStatusDidShow privacyInfo:AMapPrivacyInfoStatusDidContain];
    [MAMapView updatePrivacyAgree:AMapPrivacyAgreeStatusDidAgree];
    AMapServices.sharedServices.enableHTTPS = YES;
    AMapServices.sharedServices.apiKey = apiKey;
    return [[TripMapProbeContainer alloc] initWithMap];
#else
    return nil;
#endif
}
@end
