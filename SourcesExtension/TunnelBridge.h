#import <Foundation/Foundation.h>
#import <NetworkExtension/NetworkExtension.h>
#import <Libbox/Libbox.h>

@interface FLXTunnelBridge : NSObject <LibboxPlatformInterface>
@property (nonatomic, assign) int32_t utunFD;
@property (nonatomic, weak) NEPacketTunnelProvider *provider;
@property (nonatomic, copy) NSArray<NSString *> *excludedIPs;
@end
