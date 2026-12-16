#import <FxPlug/FxPlugSDK.h>
#import <Foundation/Foundation.h>

int main(int argc, const char *argv[]) {
    NSLog(@"[NOCTURNE BG REMOVER] XPC main entered; starting FxPrincipal service.");
    @autoreleasepool {
        [FxPrincipal startServicePrincipal];
    }
    // Apple's API is expected to keep the service listening. If it returns,
    // record that fact so the host disconnect can be correlated with service exit.
    NSLog(@"[NOCTURNE BG REMOVER] FxPrincipal startServicePrincipal returned; XPC main is exiting.");
    return 0;
}
