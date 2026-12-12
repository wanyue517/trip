#import "MapProbeBridge.h"
#import <TargetConditionals.h>

#if !TARGET_OS_SIMULATOR && __has_include(<MAMapKit/MAMapKit.h>) && __has_include(<AMapFoundationKit/AMapFoundationKit.h>)
#define TRIP_HAS_AMAP 1
#import <AMapFoundationKit/AMapFoundationKit.h>
#import <MAMapKit/MAMapKit.h>

@interface TripMapProbeContainer : UIView <MAMapViewDelegate>
@property (nonatomic, strong) MAMapView *map;
@property (nonatomic, strong) NSMutableDictionary<NSNumber *, MAPointAnnotation *> *stops;
@property (nonatomic, strong) NSMutableSet<MAPolyline *> *schematics;
@property (nonatomic) BOOL fitted;
@property (nonatomic, copy, nullable) void (^onFailure)(void);
- (nullable instancetype)initWithStops:(NSArray<NSDictionary<NSString *, id> *> *)stops
                                lines:(NSArray<NSDictionary<NSString *, id> *> *)lines
                            onFailure:(void (^ _Nullable)(void))onFailure;
@end

@implementation TripMapProbeContainer
- (nullable instancetype)initWithStops:(NSArray<NSDictionary<NSString *, id> *> *)stops
                                lines:(NSArray<NSDictionary<NSString *, id> *> *)lines
                            onFailure:(void (^ _Nullable)(void))onFailure {
    self = [super initWithFrame:CGRectZero];
    if (!self) { return nil; }

    MAMapView *map = [[MAMapView alloc] initWithFrame:CGRectZero];
    if (!map) { return nil; }
    self.map = map;
    self.stops = [NSMutableDictionary dictionary];
    self.schematics = [NSMutableSet set];
    self.onFailure = onFailure;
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

    for (NSDictionary *stop in stops) {
        MAPointAnnotation *point = [[MAPointAnnotation alloc] init];
        point.coordinate = CLLocationCoordinate2DMake([stop[@"latitude"] doubleValue], [stop[@"longitude"] doubleValue]);
        point.title = stop[@"name"];
        self.stops[stop[@"index"]] = point;
        [map addAnnotation:point];
    }
    for (NSDictionary *line in lines) {
        NSArray<NSArray<NSNumber *> *> *points = line[@"points"];
        if (points.count < 2) { continue; }
        NSMutableData *data = [NSMutableData dataWithLength:points.count * sizeof(CLLocationCoordinate2D)];
        CLLocationCoordinate2D *coordinates = data.mutableBytes;
        for (NSUInteger i = 0; i < points.count; i++) {
            coordinates[i] = CLLocationCoordinate2DMake(points[i][0].doubleValue, points[i][1].doubleValue);
        }
        MAPolyline *overlay = [MAPolyline polylineWithCoordinates:coordinates count:points.count];
        if (!overlay) { continue; }
        if ([line[@"schematic"] boolValue]) { [self.schematics addObject:overlay]; }
        [map addOverlay:overlay];
    }
    return self;
}

- (void)mapViewDidFailLoadingMap:(MAMapView *)mapView withError:(NSError *)error {
    if (self.onFailure) { self.onFailure(); }
}

- (void)layoutSubviews {
    [super layoutSubviews];
    if (self.fitted || CGRectIsEmpty(self.map.bounds)) { return; }
    self.fitted = YES;
    NSArray<MAPointAnnotation *> *stops = self.stops.allValues;
    if (stops.count == 1) {
        [self.map setRegion:MACoordinateRegionMake(stops.firstObject.coordinate, MACoordinateSpanMake(0.1, 0.1)) animated:NO];
    } else if (stops.count > 1) {
        [self.map showAnnotations:stops edgePadding:UIEdgeInsetsMake(32, 32, 44, 32) animated:NO];
    }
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
    BOOL schematic = [self.schematics containsObject:(MAPolyline *)overlay];
    renderer.strokeColor = schematic ? UIColor.systemGrayColor : UIColor.systemBlueColor;
    renderer.lineWidth = schematic ? 3 : 4;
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
    return [self makeRouteMapWithAPIKey:apiKey stops:@[
        @{@"latitude": @30.66, @"longitude": @104.06, @"index": @0, @"name": @"成都 · 示例节点"},
        @{@"latitude": @29.57, @"longitude": @103.76, @"index": @1, @"name": @"乐山 · 示例节点"}
    ] lines:@[@{@"points": @[@[@30.66, @104.06], @[@29.57, @103.76]], @"schematic": @YES}] onFailure:nil];
}

+ (nullable UIView *)makeRouteMapWithAPIKey:(NSString *)apiKey
                                    stops:(NSArray<NSDictionary<NSString *, id> *> *)stops
                                    lines:(NSArray<NSDictionary<NSString *, id> *> *)lines
                                onFailure:(void (^ _Nullable)(void))onFailure {
#if TRIP_HAS_AMAP
    [MAMapView updatePrivacyShow:AMapPrivacyShowStatusDidShow privacyInfo:AMapPrivacyInfoStatusDidContain];
    [MAMapView updatePrivacyAgree:AMapPrivacyAgreeStatusDidAgree];
    AMapServices.sharedServices.enableHTTPS = YES;
    AMapServices.sharedServices.apiKey = apiKey;
    return [[TripMapProbeContainer alloc] initWithStops:stops lines:lines onFailure:onFailure];
#else
    return nil;
#endif
}

+ (void)selectStop:(NSInteger)index onMap:(UIView *)map {
#if TRIP_HAS_AMAP
    if (![map isKindOfClass:TripMapProbeContainer.class]) { return; }
    TripMapProbeContainer *container = (TripMapProbeContainer *)map;
    MAPointAnnotation *stop = container.stops[@(index)];
    if (stop) { [container.map selectAnnotation:stop animated:YES]; }
#endif
}
@end
