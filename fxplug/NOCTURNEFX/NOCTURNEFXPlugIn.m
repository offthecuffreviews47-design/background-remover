#import "NOCTURNEFXPlugIn.h"

#import <CoreImage/CoreImage.h>
#import <CoreVideo/CoreVideo.h>
#import <IOSurface/IOSurface.h>
#import <ImageIO/ImageIO.h>
#import <Vision/Vision.h>

#import <dispatch/dispatch.h>

#define NOCTURNE_LOG(fmt, ...) NSLog(@"[NOCTURNE BG REMOVER] " fmt, ##__VA_ARGS__)

static const UInt32 kNOCTURNEQualityParameter = 1001;
static const UInt32 kNOCTURNEEdgeFeatherParameter = 1002;
static const UInt32 kNOCTURNEEdgeContractionParameter = 1003;

typedef struct {
    double quality;
    double edgeFeather;
    double edgeContraction;
} NOCTURNEPluginState;

// Reuse Vision's request and serialize access. FxPlug can render frames on
// multiple threads; a single request must not be mutated concurrently.
static VNGeneratePersonSegmentationRequest *NOCTURNESegmentationRequest(void) {
    static VNGeneratePersonSegmentationRequest *request = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        request = [VNGeneratePersonSegmentationRequest new];
        request.outputPixelFormat = kCVPixelFormatType_OneComponent32Float;
    });
    return request;
}

static NSLock *NOCTURNESegmentationLock(void) {
    static NSLock *lock = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{ lock = [NSLock new]; });
    return lock;
}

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
        NOCTURNE_LOG(@"Filter instance initialized; API manager: %@.", newApiManager ? @"present" : @"nil");
    }
    return self;
}

- (BOOL)properties:(NSDictionary * _Nonnull *)properties error:(NSError * _Nullable *)error {
    NOCTURNE_LOG(@"Filter properties requested.");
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
    NOCTURNE_LOG(@"Adding filter parameters.");
    id<FxParameterCreationAPI_v5> parameterAPI =
        [self.apiManager apiForProtocol:@protocol(FxParameterCreationAPI_v5)];
    if (!parameterAPI) {
        NOCTURNE_LOG(@"Parameter creation API unavailable.");
        if (error) *error = NOCTURNEError(kFxError_APIUnavailable,
                                          @"NOCTURNE could not obtain the FxPlug parameter API.");
        return NO;
    }

    BOOL added = [parameterAPI addFloatSliderWithName:@"Matte Quality (Fast to Accurate)"
                                           parameterID:kNOCTURNEQualityParameter
                                           defaultValue:2.0
                                           parameterMin:0.0
                                           parameterMax:2.0
                                                sliderMin:0.0
                                                sliderMax:2.0
                                                    delta:1.0
                                           parameterFlags:kFxParameterFlag_DEFAULT];
    if (!added) {
        if (error) *error = NOCTURNEError(kFxError_InvalidParameter,
                                          @"NOCTURNE could not create the Matte Quality control.");
        return NO;
    }

    added = [parameterAPI addFloatSliderWithName:@"Edge Feather"
                                      parameterID:kNOCTURNEEdgeFeatherParameter
                                      defaultValue:0.75
                                      parameterMin:0.0
                                      parameterMax:4.0
                                           sliderMin:0.0
                                           sliderMax:4.0
                                               delta:0.1
                                      parameterFlags:kFxParameterFlag_DEFAULT];
    if (!added && error) {
        *error = NOCTURNEError(kFxError_InvalidParameter,
                               @"NOCTURNE could not create the Edge Feather control.");
    }
    if (!added) return NO;
    added = [parameterAPI addFloatSliderWithName:@"Edge Contraction"
                                      parameterID:kNOCTURNEEdgeContractionParameter
                                      defaultValue:1.5
                                      parameterMin:0.0
                                      parameterMax:8.0
                                           sliderMin:0.0
                                           sliderMax:8.0
                                               delta:0.25
                                      parameterFlags:kFxParameterFlag_DEFAULT];
    if (!added && error) {
        *error = NOCTURNEError(kFxError_InvalidParameter,
                               @"NOCTURNE could not create the Edge Contraction control.");
    }
    NOCTURNE_LOG(@"Parameter creation finished; success: %@.", added ? @"YES" : @"NO");
    return added;
}

- (BOOL)pluginState:(NSData * _Nonnull *)pluginState
             atTime:(CMTime)renderTime
            quality:(FxQuality)qualityLevel
              error:(NSError **)error {
    static dispatch_once_t stateLogToken;
    dispatch_once(&stateLogToken, ^{ NOCTURNE_LOG(@"First pluginState request received."); });
    id<FxParameterRetrievalAPI_v6> parameterAPI =
        [self.apiManager apiForProtocol:@protocol(FxParameterRetrievalAPI_v6)];
    if (!parameterAPI) {
        NOCTURNE_LOG(@"Parameter retrieval API unavailable during pluginState.");
        if (error) *error = NOCTURNEError(kFxError_APIUnavailable,
                                          @"NOCTURNE could not obtain parameter values.");
        return NO;
    }

    double quality = 0.0;
    double edgeFeather = 0.25;
    double edgeContraction = 1.5;
    [parameterAPI getFloatValue:&quality
                 fromParameter:kNOCTURNEQualityParameter
                        atTime:renderTime];
    [parameterAPI getFloatValue:&edgeFeather
                 fromParameter:kNOCTURNEEdgeFeatherParameter
                        atTime:renderTime];
    [parameterAPI getFloatValue:&edgeContraction
                 fromParameter:kNOCTURNEEdgeContractionParameter
                        atTime:renderTime];

    NOCTURNEPluginState state = {
        .quality = fmin(2.0, fmax(0.0, quality)),
        .edgeFeather = fmin(4.0, fmax(0.0, edgeFeather)),
        .edgeContraction = fmin(8.0, fmax(0.0, edgeContraction))
    };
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
    static dispatch_once_t renderLogToken;
    dispatch_once(&renderLogToken, ^{ NOCTURNE_LOG(@"First renderDestinationImage request received."); });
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

    NOCTURNEPluginState state = { .quality = 2.0, .edgeFeather = 0.25, .edgeContraction = 1.5 };
    [pluginState getBytes:&state length:sizeof(state)];

    VNGeneratePersonSegmentationRequest *request = NOCTURNESegmentationRequest();

    // FxImageTile exposes IOSurface as an Objective-C object. Vision's
    // supported CIImage initializer avoids relying on an unavailable
    // VNImageRequestHandler IOSurface initializer in the macOS 13 SDK.
    CIImage *visionInput = [CIImage imageWithIOSurface:sourceSurface];
    VNImageRequestHandler *handler =
        [[VNImageRequestHandler alloc] initWithCIImage:visionInput options:@{}];
    NSError *visionError = nil;
    [NOCTURNESegmentationLock() lock];
    if (state.quality < 0.5) {
        request.qualityLevel = VNGeneratePersonSegmentationRequestQualityLevelFast;
    } else if (state.quality > 1.5) {
        request.qualityLevel = VNGeneratePersonSegmentationRequestQualityLevelAccurate;
    } else {
        request.qualityLevel = VNGeneratePersonSegmentationRequestQualityLevelBalanced;
    }
    BOOL visionSucceeded = [handler performRequests:@[request] error:&visionError];
    CVPixelBufferRef maskBuffer = visionSucceeded ? request.results.firstObject.pixelBuffer : NULL;
    if (maskBuffer) CVPixelBufferRetain(maskBuffer);
    [NOCTURNESegmentationLock() unlock];
    if (!visionSucceeded) {
        if (outError) *outError = NOCTURNEError(kFxError_ThirdPartyDeveloperStart + 21,
                                                visionError.localizedDescription);
        return NO;
    }

    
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
    CVPixelBufferRelease(maskBuffer);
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

    // Contract the matte before feathering. This removes low-confidence pixels
    // at the subject boundary, reducing background/wall bleed-through.
    if (state.edgeContraction > 0.01) {
        CIFilter *contract = [CIFilter filterWithName:@"CIMorphologyMinimum"];
        [contract setValue:mask forKey:kCIInputImageKey];
        [contract setValue:@(state.edgeContraction) forKey:kCIInputRadiusKey];
        CIImage *contractedMask = contract.outputImage;
        if (contractedMask) mask = [contractedMask imageByCroppingToRect:extent];
    }

    // Keep default feathering subtle; excessive blur makes background pixels
    // partially visible along the silhouette.
    if (state.edgeFeather > 0.01) {
        CIFilter *feather = [CIFilter filterWithName:@"CIGaussianBlur"];
        [feather setValue:mask forKey:kCIInputImageKey];
        [feather setValue:@(state.edgeFeather) forKey:kCIInputRadiusKey];
        CIImage *softMask = feather.outputImage;
        if (softMask) mask = [softMask imageByCroppingToRect:extent];
    }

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
