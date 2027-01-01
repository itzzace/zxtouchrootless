//
//  Util.m
//  zxtouch
//
//  Created by Jason on 2021/1/16.
//
#import "Util.h"
#import "Socket.h"
#import <zlib.h>

@implementation Util


+ (void)showAlertBoxWithOneOption:(UIViewController*)vc title:(NSString*)aTitle message:(NSString*)aMessage buttonString:(NSString*)aBts
{
    UIAlertController* alert = [UIAlertController alertControllerWithTitle:aTitle
                                                                   message:aMessage
                                   preferredStyle:UIAlertControllerStyleAlert];
     
    UIAlertAction* defaultAction = [UIAlertAction actionWithTitle:aBts style:UIAlertActionStyleDefault
       handler:^(UIAlertAction * action) {}];
     
    [alert addAction:defaultAction];
    [vc presentViewController:alert animated:YES completion:nil];
}




@end

@implementation ZXScriptStatus
@synthesize path = _path;

+ (dispatch_queue_t)queue
{
    static dispatch_queue_t queue;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ queue = dispatch_queue_create("com.zjx.zxtouch.status", DISPATCH_QUEUE_SERIAL); });
    return queue;
}

// nil when nothing answered.
+ (NSString *)ask:(NSString *)command
{
    Socket *socket = [[Socket alloc] init];
    if ([socket connect:@"127.0.0.1" byPort:6000] != 0) return nil;
    [socket send:command];
    NSString *reply = [socket recvLine];
    [socket close];
    return reply.length ? [reply stringByTrimmingCharactersInSet:NSCharacterSet.newlineCharacterSet] : nil;
}

+ (void)fetch:(void (^)(ZXScriptStatus *))completion
{
    dispatch_async([self queue], ^{
        ZXScriptStatus *status = [[ZXScriptStatus alloc] init];
        NSArray<NSString *> *parts = [[self ask:@"2533"] componentsSeparatedByString:@";;"];
        if (parts.count >= 5 && [parts[0] isEqualToString:@"0"]) {
            status->_reachable = YES;
            status->_running = parts[1].intValue == 1;
            status->_path = [parts[2].stringByStandardizingPath copy];
            status->_run = parts[3].integerValue;
            status->_total = parts[4].integerValue;
        }
        dispatch_async(dispatch_get_main_queue(), ^{ completion(status); });
    });
}

- (NSString *)path { return _path ?: @""; }

- (NSString *)text
{
    return _total > 1 ? [NSString stringWithFormat:@"Run %ld of %ld", (long)_run, (long)_total] : @"Running";
}

+ (void)send:(NSString *)command completion:(void (^)(NSString *))completion
{
    dispatch_async([self queue], ^{
        NSString *reply = [self ask:command], *error = nil;
        if (!reply) error = @"ZXTouch did not respond. Make sure the tweak is running, then try again.";
        else if (![reply hasPrefix:@"0"]) error = [reply hasPrefix:@"-1;;"] ? [reply substringFromIndex:4] : reply;
        dispatch_async(dispatch_get_main_queue(), ^{ completion(error); });
    });
}

+ (void)play:(NSString *)bundlePath completion:(void (^)(NSString *))completion { [self send:[@"19" stringByAppendingString:bundlePath] completion:completion]; }
+ (void)stop:(void (^)(NSString *))completion { [self send:@"20" completion:completion]; }

@end

static uint32_t zipRead(const uint8_t *bytes, int count)
{
    uint32_t value = 0;
    for (int i = count - 1; i >= 0; i--) value = value << 8 | bytes[i];
    return value;
}

// A zip can come from anyone, so every size and offset in it is checked, and
// nothing is ever written outside the folder.
@implementation ZXUnzip

static const unsigned long long kUnzipMaxBytes = 500ULL * 1024 * 1024;
static const NSUInteger kUnzipMaxFiles = 5000;

+ (NSError *)error:(NSString *)message
{
    return [NSError errorWithDomain:@"ZXTouchZip" code:1 userInfo:@{ NSLocalizedDescriptionKey: message }];
}

// nil for a name that points outside the folder.
+ (NSString *)safePath:(NSString *)name in:(NSString *)folder
{
    if (name.length == 0 || [name hasPrefix:@"/"] || [name containsString:@"\\"]) return nil;
    for (NSString *part in name.pathComponents) if ([part isEqualToString:@".."]) return nil;
    return [folder stringByAppendingPathComponent:name];
}

+ (NSData *)inflate:(const uint8_t *)source length:(uint32_t)length size:(uint32_t)size
{
    NSMutableData *output = [NSMutableData dataWithLength:MAX(size, 1)];
    z_stream stream = {0};
    if (!output || inflateInit2(&stream, -MAX_WBITS) != Z_OK) return nil;
    stream.next_in = (Bytef *)source;
    stream.avail_in = length;
    stream.next_out = output.mutableBytes;
    stream.avail_out = (uInt)output.length;
    int result = inflate(&stream, Z_FINISH);
    BOOL complete = result == Z_STREAM_END && stream.total_out == size;
    inflateEnd(&stream);
    if (!complete) return nil;
    output.length = size;
    return output;
}

+ (BOOL)unzip:(NSURL *)zip into:(NSString *)folder error:(NSError **)error
{
    NSError *(^fail)(NSString *) = ^(NSString *message) { return [self error:message]; };
    NSError *problem = nil;
    NSData *data = [NSData dataWithContentsOfURL:zip options:NSDataReadingMappedIfSafe error:error];
    if (!data) return NO;
    const uint8_t *bytes = data.bytes;
    NSUInteger length = data.length;

    // The list of files is found from the end of the zip.
    NSUInteger end = NSNotFound;
    for (NSUInteger i = length >= 22 ? length - 22 : 0, tries = 0; length >= 22 && tries <= 65535; i--, tries++) {
        if (zipRead(bytes + i, 4) == 0x06054b50) { end = i; break; }
        if (i == 0) break;
    }
    if (end == NSNotFound) { if (error) *error = fail(@"This is not a zip file."); return NO; }
    NSUInteger count = zipRead(bytes + end + 10, 2), position = zipRead(bytes + end + 16, 4);
    if (count > kUnzipMaxFiles) { if (error) *error = fail(@"This zip has too many files."); return NO; }

    NSFileManager *files = NSFileManager.defaultManager;
    if (![files createDirectoryAtPath:folder withIntermediateDirectories:YES attributes:nil error:error]) return NO;
    unsigned long long total = 0;
    for (NSUInteger i = 0; i < count && !problem; i++) {
        @autoreleasepool {
            if (position + 46 > length || zipRead(bytes + position, 4) != 0x02014b50) { problem = fail(@"This zip is damaged."); break; }
            const uint8_t *entry = bytes + position;
            uint32_t flags = zipRead(entry + 8, 2), method = zipRead(entry + 10, 2), crc = zipRead(entry + 16, 4);
            uint32_t packed = zipRead(entry + 20, 4), size = zipRead(entry + 24, 4);
            NSUInteger nameLength = zipRead(entry + 28, 2), skip = nameLength + zipRead(entry + 30, 2) + zipRead(entry + 32, 2);
            uint32_t mode = zipRead(entry + 38, 4) >> 16;
            NSUInteger local = zipRead(entry + 42, 4);
            if (position + 46 + nameLength > length) { problem = fail(@"This zip is damaged."); break; }
            NSString *name = [[NSString alloc] initWithBytes:entry + 46 length:nameLength encoding:NSUTF8StringEncoding]
                ?: [[NSString alloc] initWithBytes:entry + 46 length:nameLength encoding:NSISOLatin1StringEncoding];
            position += 46 + skip;

            if ([name hasPrefix:@"__MACOSX/"] || [name.lastPathComponent isEqualToString:@".DS_Store"]) continue;
            if ((mode & 0170000) == 0120000) continue; // a link could point anywhere
            NSString *path = [self safePath:name in:folder];
            if (!path) { problem = fail(@"This zip has a file with an unsafe name."); break; }
            if ([name hasSuffix:@"/"]) {
                [files createDirectoryAtPath:path withIntermediateDirectories:YES attributes:nil error:&problem];
                continue;
            }
            if (flags & 1) { problem = fail(@"This zip has a password."); break; }
            total += size;
            if (total > kUnzipMaxBytes) { problem = fail(@"This zip is too big."); break; }
            if (local + 30 > length || zipRead(bytes + local, 4) != 0x04034b50) { problem = fail(@"This zip is damaged."); break; }
            NSUInteger start = local + 30 + zipRead(bytes + local + 26, 2) + zipRead(bytes + local + 28, 2);
            if (start + packed > length) { problem = fail(@"This zip is damaged."); break; }

            NSData *contents = method == 0 && packed == size ? [NSData dataWithBytes:bytes + start length:size]
                             : (method == 8 ? [self inflate:bytes + start length:packed size:size] : nil);
            if (!contents || crc32(0, contents.bytes, (uInt)contents.length) != crc) { problem = fail(@"This zip is damaged, or uses a format ZXTouch cannot open."); break; }
            [files createDirectoryAtPath:path.stringByDeletingLastPathComponent withIntermediateDirectories:YES attributes:nil error:nil];
            [contents writeToFile:path options:NSDataWritingAtomic error:&problem];
        }
    }
    if (problem && error) *error = problem;
    return problem == nil;
}

@end
