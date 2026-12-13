#import <Foundation/Foundation.h>
#import <FxPlug/FxPlugSDK.h>

@interface NOCTURNEFXPlugIn : NSObject <FxTileableEffect>
@property (nonatomic, assign) id<PROAPIAccessing> apiManager;
@end
