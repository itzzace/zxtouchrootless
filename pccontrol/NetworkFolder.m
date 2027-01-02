#import "NetworkFolder.h"
#import <Foundation/Foundation.h>
#import "GCDWebServer.h"
#import "GCDWebServerConnection.h"
#import "GCDWebServerDataRequest.h"
#import "GCDWebServerDataResponse.h"
#import "GCDWebServerFileRequest.h"
#import "GCDWebServerFileResponse.h"
#import "../zxtouch/zxtouch/NetworkFolderSettings.h"
#import "../zxtouch/zxtouch/PlaySettingsStore.h"
#import "../zxtouch/zxtouch/ScriptSchedule.h"
#include "RemoteAuth.h"

// The part of WebDAV that Finder, Windows and the Files app need.

#ifndef ZX_NETWORK_FOLDER_ROOT
#define ZX_NETWORK_FOLDER_ROOT @"/var/mobile/Library/ZXTouch/scripts"
#endif

static GCDWebServerResponse *reply(NSInteger status) { return [GCDWebServerResponse responseWithStatusCode:status]; }

static GCDWebServerResponse *xmlReply(NSInteger status, NSString *body)
{
    NSString *text = [@"<?xml version=\"1.0\" encoding=\"utf-8\"?>\n" stringByAppendingString:body];
    GCDWebServerDataResponse *response = [GCDWebServerDataResponse responseWithData:[text dataUsingEncoding:NSUTF8StringEncoding] contentType:@"application/xml; charset=\"utf-8\""];
    response.statusCode = status;
    return response;
}

static NSString *escaped(NSString *text)
{
    text = [text stringByReplacingOccurrencesOfString:@"&" withString:@"&amp;"];
    text = [text stringByReplacingOccurrencesOfString:@"<" withString:@"&lt;"];
    return [text stringByReplacingOccurrencesOfString:@">" withString:@"&gt;"];
}

static NSString *rootFolder(void) { return [ZX_NETWORK_FOLDER_ROOT stringByResolvingSymlinksInPath]; }

static BOOL isInside(NSString *path, NSString *root) { return [path isEqualToString:root] || [path hasPrefix:[root stringByAppendingString:@"/"]]; }

// nil when it is outside the scripts folder, also by way of a link.
static NSString *filePath(NSString *requested)
{
    if (!requested || [requested rangeOfString:@"\0"].location != NSNotFound) return nil;
    for (NSString *part in requested.pathComponents) if ([part isEqualToString:@".."]) return nil;
    NSString *root = rootFolder();
    NSString *path = [[root stringByAppendingPathComponent:requested] stringByStandardizingPath];
    if ([path isEqualToString:root]) return root;
    NSString *folder = [path.stringByDeletingLastPathComponent stringByResolvingSymlinksInPath];
    if (!isInside(folder, root)) return nil;
    path = [folder stringByAppendingPathComponent:path.lastPathComponent];
    return isInside([path stringByResolvingSymlinksInPath], root) ? path : nil;
}

static BOOL exists(NSString *path, BOOL *isFolder) { return [[NSFileManager defaultManager] fileExistsAtPath:path isDirectory:isFolder]; }

static NSString *httpDate(NSDate *date)
{
    NSDateFormatter *formatter = [[NSDateFormatter alloc] init];
    formatter.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
    formatter.timeZone = [NSTimeZone timeZoneWithAbbreviation:@"GMT"];
    formatter.dateFormat = @"EEE, dd MMM yyyy HH:mm:ss 'GMT'";
    return [formatter stringFromDate:date ?: [NSDate date]];
}

static NSString *describe(NSString *path)
{
    BOOL isFolder = NO;
    if (!exists(path, &isFolder)) return @"";
    NSDictionary *attributes = [[NSFileManager defaultManager] attributesOfItemAtPath:path error:nil];
    NSString *relative = [path substringFromIndex:rootFolder().length];
    NSMutableCharacterSet *allowed = [[NSCharacterSet URLPathAllowedCharacterSet] mutableCopy];
    [allowed removeCharactersInString:@"&;"];
    NSString *href = [relative stringByAddingPercentEncodingWithAllowedCharacters:allowed];
    if (isFolder && ![href hasSuffix:@"/"]) href = [href stringByAppendingString:@"/"];
    NSMutableString *xml = [NSMutableString stringWithFormat:@"<D:response><D:href>%@</D:href><D:propstat><D:prop><D:displayname>%@</D:displayname>",
                            href, escaped(relative.length ? path.lastPathComponent : @"ZXTouch")];
    if (isFolder) [xml appendString:@"<D:resourcetype><D:collection/></D:resourcetype>"];
    else [xml appendFormat:@"<D:resourcetype/><D:getcontentlength>%llu</D:getcontentlength>", attributes.fileSize];
    [xml appendFormat:@"<D:getlastmodified>%@</D:getlastmodified>", httpDate(attributes.fileModificationDate)];
    [xml appendString:@"<D:supportedlock><D:lockentry><D:lockscope><D:exclusive/></D:lockscope><D:locktype><D:write/></D:locktype></D:lockentry></D:supportedlock>"];
    [xml appendString:@"</D:prop><D:status>HTTP/1.1 200 OK</D:status></D:propstat></D:response>"];
    return xml;
}

static GCDWebServerResponse *list(NSString *path, NSString *depth)
{
    BOOL isFolder = NO;
    if (!exists(path, &isFolder)) return reply(404);
    NSMutableString *xml = [NSMutableString stringWithFormat:@"<D:multistatus xmlns:D=\"DAV:\">%@", describe(path)];
    if (isFolder && ![depth isEqualToString:@"0"]) {
        for (NSString *name in [[NSFileManager defaultManager] contentsOfDirectoryAtPath:path error:nil]) {
            // Links that lead out of the scripts folder are left out.
            NSString *item = [path stringByAppendingPathComponent:name];
            if (isInside([item stringByResolvingSymlinksInPath], rootFolder())) [xml appendString:describe(item)];
        }
    }
    [xml appendString:@"</D:multistatus>"];
    return xmlReply(207, xml);
}

static GCDWebServerResponse *put(GCDWebServerFileRequest *request, NSString *path)
{
    NSFileManager *files = [NSFileManager defaultManager];
    BOOL isFolder = NO, replaced = exists(path, &isFolder);
    if (isFolder) return reply(405);
    if (!exists(path.stringByDeletingLastPathComponent, &isFolder) || !isFolder) return reply(409);
    NSString *uploaded = request.temporaryPath;
    if (!exists(uploaded, NULL) && ![files createFileAtPath:uploaded contents:nil attributes:nil]) return reply(500);
    // The old file is only gone once the new one is complete.
    BOOL saved = replaced ? [files replaceItemAtURL:[NSURL fileURLWithPath:path] withItemAtURL:[NSURL fileURLWithPath:uploaded]
                                     backupItemName:nil options:0 resultingItemURL:NULL error:nil]
                          : [files moveItemAtPath:uploaded toPath:path error:nil];
    return reply(saved ? (replaced ? 204 : 201) : 500);
}

static GCDWebServerResponse *copyOrMove(GCDWebServerRequest *request, NSString *path)
{
    NSFileManager *files = [NSFileManager defaultManager];
    NSString *destination = request.headers[@"Destination"];
    NSString *target = filePath([NSURLComponents componentsWithString:destination ?: @""].path);
    BOOL isFolder = NO, move = [request.method isEqualToString:@"MOVE"];
    if (!target || [target isEqualToString:rootFolder()] || [path isEqualToString:rootFolder()]) return reply(403);
    if (!exists(path, NULL)) return reply(404);
    if ([target isEqualToString:path] || [target hasPrefix:[path stringByAppendingString:@"/"]]) return reply(403);
    if (!exists(target.stringByDeletingLastPathComponent, &isFolder) || !isFolder) return reply(409);
    // Changing only the case of a name finds the same file again.
    BOOL sameFile = move && [target caseInsensitiveCompare:path] == NSOrderedSame;
    BOOL replaced = !sameFile && exists(target, NULL);
    if (replaced) {
        if ([request.headers[@"Overwrite"] isEqualToString:@"F"]) return reply(412);
        if (![files removeItemAtPath:target error:nil]) return reply(500);
    }
    BOOL worked = move ? [files moveItemAtPath:path toPath:target error:nil] : [files copyItemAtPath:path toPath:target error:nil];
    if (worked && move) {
        ZXScheduleMove(path, target);
        ZXPlaySettingsMove(path, target);
    }
    return reply(worked ? (replaced ? 204 : 201) : 500);
}

static GCDWebServerResponse *handle(GCDWebServerRequest *request)
{
    NSString *method = request.method, *path = filePath(request.path);
    NSFileManager *files = [NSFileManager defaultManager];
    BOOL isFolder = NO, atRoot = [path isEqualToString:rootFolder()];
    if (!path) return reply(403);

    if ([method isEqualToString:@"OPTIONS"]) {
        GCDWebServerResponse *response = reply(200);
        [response setValue:@"1, 2" forAdditionalHeader:@"DAV"];
        [response setValue:@"DAV" forAdditionalHeader:@"MS-Author-Via"];
        [response setValue:@"OPTIONS, GET, HEAD, PUT, DELETE, MKCOL, COPY, MOVE, PROPFIND, PROPPATCH, LOCK, UNLOCK" forAdditionalHeader:@"Allow"];
        return response;
    }
    if ([method isEqualToString:@"PROPFIND"]) return list(path, request.headers[@"Depth"]);
    if ([method isEqualToString:@"GET"]) {
        if (!exists(path, &isFolder)) return reply(404);
        if (!isFolder) return [GCDWebServerFileResponse responseWithFile:path byteRange:request.byteRange];
        return [GCDWebServerDataResponse responseWithText:@"This is the ZXTouch scripts folder. Open this address as a network folder instead of in a browser."];
    }
    if ([method isEqualToString:@"PUT"]) return atRoot ? reply(405) : put((GCDWebServerFileRequest *)request, path);
    if ([method isEqualToString:@"DELETE"]) {
        if (atRoot) return reply(403);
        if (!exists(path, NULL)) return reply(404);
        // Its schedule stays. Finder deletes a folder first when it replaces it,
        // and the scheduler cleans up after scripts that are really gone.
        return reply([files removeItemAtPath:path error:nil] ? 204 : 500);
    }
    if ([method isEqualToString:@"MKCOL"]) {
        if (exists(path, NULL)) return reply(405);
        if (!exists(path.stringByDeletingLastPathComponent, NULL)) return reply(409);
        return reply([files createDirectoryAtPath:path withIntermediateDirectories:NO attributes:nil error:nil] ? 201 : 500);
    }
    if ([method isEqualToString:@"COPY"] || [method isEqualToString:@"MOVE"]) return copyOrMove(request, path);
    if ([method isEqualToString:@"PROPPATCH"]) return list(path, @"0");
    if ([method isEqualToString:@"LOCK"]) {
        // Finder only writes to folders that can be locked. Nothing is really
        // locked, which is fine for one person.
        NSString *token = [@"opaquelocktoken:" stringByAppendingString:[NSUUID UUID].UUIDString];
        GCDWebServerResponse *response = xmlReply(200, [NSString stringWithFormat:
            @"<D:prop xmlns:D=\"DAV:\"><D:lockdiscovery><D:activelock><D:locktype><D:write/></D:locktype><D:lockscope><D:exclusive/></D:lockscope>"
            @"<D:depth>0</D:depth><D:timeout>Second-3600</D:timeout><D:locktoken><D:href>%@</D:href></D:locktoken></D:activelock></D:lockdiscovery></D:prop>", token]);
        [response setValue:[NSString stringWithFormat:@"<%@>", token] forAdditionalHeader:@"Lock-Token"];
        return response;
    }
    if ([method isEqualToString:@"UNLOCK"]) return reply(204);
    return reply(405);
}

// Makes each address wait longer after every few wrong passwords.
@interface ZXNetworkFolderConnection : GCDWebServerConnection
@end

@implementation ZXNetworkFolderConnection

- (GCDWebServerResponse *)preflightRequest:(GCDWebServerRequest *)request
{
    static NSMutableDictionary<NSString *, NSDictionary *> *failures;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ failures = [NSMutableDictionary dictionary]; });
    NSString *address = [self.remoteAddressString componentsSeparatedByString:@":"].firstObject ?: @"";
    @synchronized (failures) {
        NSTimeInterval now = [NSProcessInfo processInfo].systemUptime;
        NSTimeInterval wait = [failures[address][@"until"] doubleValue] - now;
        if (wait > 0) {
            GCDWebServerResponse *response = reply(429);
            [response setValue:[NSString stringWithFormat:@"%d", (int)wait + 1] forAdditionalHeader:@"Retry-After"];
            return response;
        }
        GCDWebServerResponse *refused = [super preflightRequest:request];
        // The first request never has a password, which is not a guess.
        NSString *given = request.headers[@"Authorization"];
        if (!given) return refused;
        if (!refused) {
            [failures removeObjectForKey:address];
        } else {
            unsigned count = [failures[address][@"count"] unsignedIntValue] + 1;
            if (failures.count > 256) [failures removeAllObjects];
            failures[address] = @{ @"count": @(count), @"until": @(now + zxAuthDelaySeconds(count)) };
        }
        return refused;
    }
}

@end

static void reload(void)
{
    static GCDWebServer *server;
    [server stop];
    server = nil;
    NSString *password = ZXNetworkFolderPassword();
    // Never open without an explicit choice to have no password.
    if (!ZXNetworkFolderIsEnabled() || !password) return;
    [[NSFileManager defaultManager] createDirectoryAtPath:ZX_NETWORK_FOLDER_ROOT withIntermediateDirectories:YES attributes:nil error:nil];
    server = [[GCDWebServer alloc] init];
    [server addHandlerWithMatchBlock:^GCDWebServerRequest *(NSString *method, NSURL *url, NSDictionary *headers, NSString *path, NSDictionary *query) {
        Class kind = [method isEqualToString:@"PUT"] ? [GCDWebServerFileRequest class] : [GCDWebServerDataRequest class];
        return [[kind alloc] initWithMethod:method url:url headers:headers path:path query:query];
    } processBlock:^GCDWebServerResponse *(GCDWebServerRequest *request) { return handle(request); }];
    NSMutableDictionary *options = [@{
        GCDWebServerOption_Port: @(ZX_NETWORK_FOLDER_PORT),
        GCDWebServerOption_ServerName: @"ZXTouch",
        GCDWebServerOption_ConnectionClass: [ZXNetworkFolderConnection class],
        GCDWebServerOption_AutomaticallySuspendInBackground: @NO,
    } mutableCopy];
    if (password.length) {
        options[GCDWebServerOption_AuthenticationMethod] = GCDWebServerAuthenticationMethod_DigestAccess;
        options[GCDWebServerOption_AuthenticationAccounts] = @{ ZX_NETWORK_FOLDER_USER: password };
    }
    NSError *error = nil;
    if (![server startWithOptions:options error:&error]) NSLog(@"com.zjx.springboard: network folder did not start: %@", error);
}

void zxWatchNetworkFolder(void)
{
    static int token;
    notify_register_dispatch(ZX_NETWORK_FOLDER_CHANGED, &token, dispatch_get_main_queue(), ^(int token) { reload(); });
    dispatch_async(dispatch_get_main_queue(), ^{ reload(); });
}
