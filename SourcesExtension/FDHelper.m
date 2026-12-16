#import "FDHelper.h"

int FLXGetPacketFlowFD(NEPacketTunnelProvider *provider) {
    @try {
        id flow = [provider valueForKey:@"packetFlow"];
        if (!flow) { return -1; }
        NSNumber *fd = [flow valueForKeyPath:@"socket.fileDescriptor"];
        if (fd) { return fd.intValue; }
    } @catch (__unused NSException *e) {
    }
    return -1;
}
