#import "TunnelBridge.h"

@implementation FLXTunnelBridge

- (BOOL)autoDetectInterfaceControl:(int32_t)fd error:(NSError **)error { return YES; }
- (void)clearDNSCache {}
- (BOOL)closeDefaultInterfaceMonitor:(id<LibboxInterfaceUpdateListener>)listener error:(NSError **)error { return YES; }
- (BOOL)findConnectionOwner:(int32_t)ipProtocol sourceAddress:(NSString *)sourceAddress sourcePort:(int32_t)sourcePort destinationAddress:(NSString *)destinationAddress destinationPort:(int32_t)destinationPort ret0_:(int32_t *)ret0_ error:(NSError **)error {
    if (ret0_) { *ret0_ = 0; }
    return NO;
}
- (id<LibboxNetworkInterfaceIterator>)getInterfaces:(NSError **)error { return nil; }
- (BOOL)includeAllNetworks { return NO; }
- (BOOL)openTun:(id<LibboxTunOptions>)options ret0_:(int32_t *)ret0_ error:(NSError **)error {
    if (!options) {
        if (error) { *error = [NSError errorWithDomain:@"flyx.tunnel" code:4 userInfo:@{NSLocalizedDescriptionKey: @"缺少 TunOptions"}]; }
        return NO;
    }
    NEPacketTunnelProvider *provider = self.provider;
    if (!provider) {
        if (error) { *error = [NSError errorWithDomain:@"flyx.tunnel" code:4 userInfo:@{NSLocalizedDescriptionKey: @"没有 provider"}]; }
        return NO;
    }

    NEPacketTunnelNetworkSettings *settings = [[NEPacketTunnelNetworkSettings alloc] initWithTunnelRemoteAddress:@"172.19.0.1"];
    settings.MTU = @(options.getMTU);
    id<LibboxRoutePrefixIterator> prefixes = [options getInet4Address];
    NSMutableArray<NSString *> *addresses = [NSMutableArray array];
    NSMutableArray<NSString *> *masks = [NSMutableArray array];
    while (prefixes && [prefixes hasNext]) {
        LibboxRoutePrefix *prefix = [prefixes next];
        if (prefix) {
            [addresses addObject:prefix.address];
            [masks addObject:prefix.mask];
        }
    }
    if (addresses.count == 0) {
        [addresses addObject:@"172.19.0.1"];
        [masks addObject:@"255.255.255.252"];
    }
    NEIPv4Settings *ipv4 = [[NEIPv4Settings alloc] initWithAddresses:addresses subnetMasks:masks];
    ipv4.includedRoutes = @[[NEIPv4Route defaultRoute]];
    NSMutableArray<NEIPv4Route *> *excluded = [NSMutableArray arrayWithObjects:
        [[NEIPv4Route alloc] initWithDestinationAddress:@"127.0.0.0" subnetMask:@"255.0.0.0"],
        [[NEIPv4Route alloc] initWithDestinationAddress:@"1.1.1.1" subnetMask:@"255.255.255.255"],
        [[NEIPv4Route alloc] initWithDestinationAddress:@"8.8.8.8" subnetMask:@"255.255.255.255"],
        nil];
    for (NSString *ip in self.excludedIPs) {
        if (ip.length > 0) {
            [excluded addObject:[[NEIPv4Route alloc] initWithDestinationAddress:ip subnetMask:@"255.255.255.255"]];
        }
    }
    ipv4.excludedRoutes = excluded;
    settings.IPv4Settings = ipv4;
    NEDNSSettings *dns = [[NEDNSSettings alloc] initWithServers:@[@"1.1.1.1", @"8.8.8.8"]];
    dns.matchDomains = @[@""];
    settings.DNSSettings = dns;

    // 必须在后台队列设置，避免在某些调用线程上与 NE 回调死锁。
    __block NSError *setError = nil;
    __block int32_t fdResult = -1;
    dispatch_semaphore_t sem = dispatch_semaphore_create(0);
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        [provider setTunnelNetworkSettings:settings completionHandler:^(NSError * _Nullable err) {
            setError = err;
            if (!err) {
                // 先用 libbox 自带的扫描（和 sing-box 官方客户端一致），再退回 KVC。
                fdResult = LibboxGetTunnelFileDescriptor();
                if (fdResult < 0) {
                    @try {
                        id flow = [provider valueForKey:@"packetFlow"];
                        if (flow) {
                            NSNumber *fdNumber = [flow valueForKeyPath:@"socket.fileDescriptor"];
                            if (fdNumber) { fdResult = fdNumber.intValue; }
                        }
                    } @catch (__unused NSException *exception) {
                        fdResult = -1;
                    }
                }
            }
            dispatch_semaphore_signal(sem);
        }];
    });
    dispatch_semaphore_wait(sem, dispatch_time(DISPATCH_TIME_NOW, (int64_t)(10 * NSEC_PER_SEC)));
    if (setError) {
        if (error) { *error = setError; }
        return NO;
    }
    if (fdResult < 0) {
        if (error) { *error = [NSError errorWithDomain:@"flyx.tunnel" code:5 userInfo:@{NSLocalizedDescriptionKey: @"无法从 packetFlow 获取 utun fd"}]; }
        return NO;
    }
    if (ret0_) { *ret0_ = fdResult; }
    return YES;
}
- (NSString *)packageNameByUid:(int32_t)uid error:(NSError **)error { return @""; }
- (LibboxWIFIState *)readWIFIState { return nil; }
- (BOOL)sendNotification:(LibboxNotification *)notification error:(NSError **)error { return YES; }
- (BOOL)startDefaultInterfaceMonitor:(id<LibboxInterfaceUpdateListener>)listener error:(NSError **)error { return YES; }
- (BOOL)uidByPackageName:(NSString *)packageName ret0_:(int32_t *)ret0_ error:(NSError **)error { if (ret0_) { *ret0_ = 0; } return NO; }
- (BOOL)underNetworkExtension { return YES; }
- (BOOL)usePlatformAutoDetectInterfaceControl { return NO; }
- (BOOL)usePlatformDefaultInterfaceMonitor { return NO; }
- (BOOL)usePlatformInterfaceGetter { return NO; }
- (BOOL)useProcFS { return NO; }
- (void)writeLog:(NSString *)message {}

@end
