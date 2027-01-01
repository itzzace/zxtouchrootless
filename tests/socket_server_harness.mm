// Runs the real pccontrol/SocketServer.xm on macOS so the tests can talk to it.
// argv: port, settings plist, "remote" or "local" (how to treat 127.0.0.1).
#import <Foundation/Foundation.h>
static int gHarnessPort;
static NSString *gHarnessSettings;
static bool gHarnessLocal;
#define PORT gHarnessPort
#define ZX_REMOTE_CONTROL_PATH gHarnessSettings
#include "../pccontrol/RemoteAuth.h"
static bool harnessPeerIsThisDevice(int fd, const struct sockaddr_in *peer)
{
    return gHarnessLocal && zxAuthPeerIsThisDevice(fd, peer);
}
#define zxAuthPeerIsThisDevice harnessPeerIsThisDevice
#include "../pccontrol/SocketServer.xm"

void processTask(UInt8 *buffer, CFWriteStreamRef client, volatile sig_atomic_t *)
{
    printf("RAN %s\n", (const char *)buffer);
    fflush(stdout);
    notifyClient((UInt8 *)[[NSString stringWithFormat:@"0;;ran;;%s\r\n", buffer] UTF8String], client);
}
void zxRunnerStreamClosed(CFWriteStreamRef) {}
dispatch_block_t zxVideoSubscribeTCPClient(int, const char *, size_t, dispatch_block_t, dispatch_block_t, NSString **error)
{
    printf("RAN video\n");
    fflush(stdout);
    *error = @"no video here";
    return nil;
}
int main(int, char **argv)
{
    gHarnessPort = atoi(argv[1]);
    gHarnessSettings = @(argv[2]);
    gHarnessLocal = strcmp(argv[3], "local") == 0;
    dispatch_async(dispatch_get_global_queue(0, 0), ^{ socketServer(); });
    dispatch_main();
}
