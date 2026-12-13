#import "NOCTURNEFXPlugIn.h"

#import <CoreImage/CoreImage.h>
#import <CoreVideo/CoreVideo.h>
#import <IOSurface/IOSurface.h>
#import <ImageIO/ImageIO.h>
#import <Vision/Vision.h>

#import <dispatch/dispatch.h>

static const UInt32 kNOCTURNEQualityParameter = 1001;

typedef struct {
    double quality;
} NOCTURNEPluginState;

static NSError *NOCTURNEError(NSInteger code, NSString *description) {
    return [NSError errorWithDomain:FxPlugErrorDomain
                               code:code
                           userInfo:@{NSLocalizedDescriptionKey: description ?: @"NOCTURNE FxPlug error"}];
}

static CIContext *NOCTURNEImageContext(void) {
    static CIContext *context = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        context = [CIContext contextWithOptions:@{
            kCIContextUseSoftwareRenderer: @NO,
            kCIContextCacheIntermediates: @NO
        }];
    });
    return context;
}

@implementation NOCTURNEFXPlugIn

- (nullable instancetype)initWithAPIManager:(id<PROAPIAccessing>)newApiManager {
    self = [super init];
    if (self) {
        _apiManager = newApiManager;
    }
    return self;
}

- (BOOL)properties:(NSDictionary * _Nonnull *)properties error:(NSError * _Nullable *)error {
    // Person segmentation needs the complete frame to avoid seams between
    // independently processed FxPlug tiles.
    *properties = @{
        kFxPropertyKey_NeedsFullBuffer: @YES,
        kFxPropertyKey_MayRemapTime: @NO,
        kFxPropertyKey_PixelTransformSupport: @(kFxPixelTransform_ScaleTranslate),
        kFxPropertyKey_VariesWhenParamsAreStatic: @NO
    };
    return YES;
}

- (BOOL)addParametersWithError:(NSError **)error {
    id<FxParameterCreationAPI_v5> parameterAPI =
        [self.apiManager apiForProtocol:@protocol(FxParameterCreationAPI_v5)];
    if (!parameterAPI) {
        if (error) *error = NOCTURNEError(kFxError_APIUnavailable,
                                          @"NOCTURNE could not obtain the FxPlug parameter API.");
        return NO;
    }

    BOOL added = [parameterAPI addFloatSliderWithName:@"Matte Quality"
                                           parameterID:kNOCTURNEQualityParameter
                                           defaultValue:1.0
                                           parameterMin:0.0
                                           parameterMax:2.0
                                                sliderMin:0.0
                                                sliderMax:2.0
                                                    delta:1.0
                                           parameterFlags:kFxParameterFlag_DEFAULT];
    if (!added && error) {
        *error = NOCTURNEError(kFxError_InvalidParameter,
                               @"NOCTURNE could not create the Matte Quality control.");
    }
    return added;
}

- (BOOL)pluginState:(NSData * _Nonnull *)pluginState
             atTime:(CMTime)renderTime
            quality:(FxQuality)qualityLevel
              error:(NSError **)error {
    id<FxParameterRetrievalAPI_v6> parameterAPI =
        [self.apiManager apiForProtocol:@protocol(FxParameterRetrievalAPI_v6)];
    if (!parameterAPI) {
        if (error) *error = NOCTURNEError(kFxError_APIUnavailable,
                                          @"NOCTURNE could not obtain parameter values.");
        return NO;
    }

    double quality = 1.0;
    [parameterAPI getFloatValue:&quality
                 fromParameter:kNOCTURNEQualityParameter
                        atTime:renderTime];

    NOCTURNEPluginState state = { .quality = fmin(2.0, fmax(0.0, quality)) };
    *pluginState = [NSData dataWithBytes:&state length:sizeof(state)];
    return (*pluginState != nil);
}

- (BOOL)destinationImageRect:(FxRect *)destinationImageRect
                sourceImages:(NSArray<FxImageTile *> *)sourceImages
            destinationImage:(FxImageTile *)destinationImage
                 pluginState:(NSData *)pluginState
                      atTime:(CMTime)renderTime
                       error:(NSError **)outError {
    if (sourceImages.count == 0) {
        if (outError) *outError = NOCTURNEError(kFxError_InvalidParameter,
                                                @"NOCTURNE received no source image.");
        return NO;
    }
    *destinationImageRect = sourceImages[0].imagePixelBounds;
    return YES;
}

- (BOOL)sourceTileRect:(FxRect *)sourceTileRect
      sourceImageIndex:(NSUInteger)sourceImageIndex
          sourceImages:(NSArray<FxImageTile *> *)sourceImages
    destinationTileRect:(FxRect)destinationTileRect
      destinationImage:(FxImageTile *)destinationImage
           pluginState:(NSData *)pluginState
                atTime:(CMTime)renderTime
                 error:(NSError **)outError {
    if (sourceImageIndex != 0) {
        if (outError) *outError = NOCTURNEError(kFxError_InvalidParameter,
                                                @"NOCTURNE only expects its primary source image.");
        return NO;
    }
    *sourceTileRect = destinationTileRect;
    return YES;
}

- (BOOL)renderDestinationImage:(FxImageTile *)destinationImage
                  sourceImages:(NSArray<FxImageTile *> *)sourceImages
                   pluginState:(NSData *)pluginState
                         atTime:(CMTime)renderTime
                          error:(NSError **)outError {
    if (sourceImages.count == 0 || pluginState.length != sizeof(NOCTURNEPluginState)) {
        if (outError) *outError = NOCTURNEError(kFxError_InvalidParameter,
                                                @"NOCTURNE received incomplete render state.");
        return NO;
    }

    IOSurfaceRef sourceSurface = (__bridge IOSurfaceRef)sourceImages[0].ioSurface;
    IOSurfaceRef destinationSurface = (__bridge IOSurfaceRef)destinationImage.ioSurface;
    if (!sourceSurface || !destinationSurface) {
        if (outError) *outError = NOCTURNEError(kFxError_InvalidParameter,
                                                @"NOCTURNE received an invalid image surface.");
        return NO;
    }

    NOCTURNEPluginState state = { .quality = 1.0 };
    [pluginState getBytes:&state length:sizeof(state)];

    VNGeneratePersonSegmentationRequest *request = [VNGeneratePersonSegmentationRequest new];
    request.outputPixelFormat = kCVPixelFormatType_OneComponent8;
    if (state.quality < 0.5) {
        request.qualityLevel = VNGeneratePersonSegmentationRequestQualityLevelFast;
    } else if (state.quality > 1.5) {
        request.qualityLevel = VNGeneratePersonSegmentationRequestQualityLevelAccurate;
    } else {
        request.qualityLevel = VNGeneratePersonSegmentationRequestQualityLevelBalanced;
    }

    // FxImageTile exposes IOSurface as an Objective-C object. Vision's
    // supported CIImage initializer avoids relying on an unavailable
    // VNImageRequestHandler IOSurface initializer in the macOS 13 SDK.
    CIImage *visionInput = [CIImage imageWithIOSurface:sourceSurface];
    VNImageRequestHandler *handler =
        [[VNImageRequestHandler alloc] initWithCIImage:visionInput options:@{}];
    NSError *visionError = nil;
    if (![handler performRequests:@[request] error:&visionError]) {
        if (outError) *outError = NOCTURNEError(kFxError_ThirdPartyDeveloperStart + 21,
                                                visionError.localizedDescription);
        return NO;
    }

    CVPixelBufferRef maskBuffer = request.results.firstObject.pixelBuffer;
    if (!maskBuffer) {
        if (outError) *outError = NOCTURNEError(kFxError_ThirdPartyDeveloperStart + 22,
                                                @"Vision did not return a person matte for this frame.");
        return NO;
    }

    CGColorSpaceRef sourceColorSpace = sourceImages[0].colorSpace;
    BOOL ownsSourceColorSpace = NO;
    if (!sourceColorSpace) {
        sourceColorSpace = CGColorSpaceCreateDeviceRGB();
        ownsSourceColorSpace = YES;
    }
    CIImage *source = [CIImage imageWithIOSurface:sourceSurface options:@{
        kCIImageColorSpace: (__bridge id)sourceColorSpace
    }];
    if (ownsSourceColorSpace) CGColorSpaceRelease(sourceColorSpace);

    CIImage *mask = [CIImage imageWithCVPixelBuffer:maskBuffer];
    CGRect extent = source.extent;
    if (CGRectIsEmpty(extent)) {
        if (outError) *outError = NOCTURNEError(kFxError_InvalidParameter,
                                                @"NOCTURNE received an empty source frame.");
        return NO;
    }

    CGAffineTransform maskTransform = CGAffineTransformMakeScale(
        extent.size.width / mask.extent.size.width,
        extent.size.height / mask.extent.size.height);
    mask = [[mask imageByApplyingTransform:maskTransform]
            imageByCroppingToRect:extent];

    CIImage *transparent = [[CIImage imageWithColor:[CIColor colorWithRed:0 green:0 blue:0 alpha:0]]
                            imageByCroppingToRect:extent];
    CIImage *output = [source imageByApplyingFilter:@"CIBlendWithMask"
                                  withInputParameters:@{
        kCIInputBackgroundImageKey: transparent,
        kCIInputMaskImageKey: mask
    }];

    CGColorSpaceRef colorSpace = destinationImage.colorSpace;
    BOOL ownsColorSpace = NO;
    if (!colorSpace) {
        colorSpace = CGColorSpaceCreateDeviceRGB();
        ownsColorSpace = YES;
    }
    [NOCTURNEImageContext() render:output
                       toIOSurface:destinationSurface
                            bounds:extent
                        colorSpace:colorSpace];
    if (ownsColorSpace) CGColorSpaceRelease(colorSpace);

    return YES;
}

@end
