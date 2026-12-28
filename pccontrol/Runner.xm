#include "Runner.h"
#include "SocketServer.h"
#include "Common.h"
#include <stdio.h>

// SpringBoard side of zxtouch-runner (see zxtouch-runner/main.m for why it
// exists). Jobs travel over the runner's own connection to the socket server,
// and the caller blocks until the runner reports how the job ended.

@interface ZXRunnerJob : NSObject
@property (nonatomic, strong) dispatch_semaphore_t signal;
@property (nonatomic) pid_t pid;
@property (nonatomic) int status;
@property (nonatomic) BOOL finished;
@property (nonatomic) BOOL capture;
@property (nonatomic) ZXShellCaptureStatus captureStatus;
@property (nonatomic, strong) NSData *stdoutData;
@property (nonatomic, strong) NSData *stderrData;
@property (nonatomic, copy) NSString *errorMessage;
@end

@implementation ZXRunnerJob
@end

static NSString *const kRunnerSecretPath = @"/var/mobile/Library/ZXTouch/config/tweak/runner.secret";

// gRunnerLock guards the stream, capabilities, the job table and the job counter.
// gRunnerWriteLock serialises writes, so blocking I/O never holds gRunnerLock.
static NSLock *gRunnerLock;
static NSLock *gRunnerWriteLock;
static CFWriteStreamRef gRunnerStream;
static BOOL gRunnerSupportsCapture;
static NSMutableDictionary<NSNumber *, ZXRunnerJob *> *gRunnerJobs;
static long long gRunnerNextJob;

static void zxRunnerInit(void)
{
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        gRunnerLock = [NSLock new];
        gRunnerWriteLock = [NSLock new];
        gRunnerJobs = [NSMutableDictionary dictionary];
    });
}

static BOOL zxRunnerSend(CFWriteStreamRef stream, NSString *line)
{
    NSData *data = [[line stringByAppendingString:@"\r\n"] dataUsingEncoding:NSUTF8StringEncoding];
    [gRunnerWriteLock lock];
    int rc = notifyClientData((const UInt8 *)data.bytes, (CFIndex)data.length, stream);
    [gRunnerWriteLock unlock];
    return rc == 0;
}

void zxRunnerRegister(const char *secret, CFWriteStreamRef stream)
{
    zxRunnerInit();

    // Port 6000 listens on every interface so ZXTouch can be driven over Wi-Fi.
    // The runner is always local, so a registration from anywhere else is not it.
    if (!stream || !zxSocketClientIsLoopback(stream)) {
        zxAppendRuntimeLog(@"ZXTouch: ignored a runner registration from a non-local connection.");
        return;
    }

    NSString *expected = [[NSString stringWithContentsOfFile:kRunnerSecretPath encoding:NSUTF8StringEncoding error:nil]
                          stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    NSString *offered = secret ? [NSString stringWithUTF8String:secret] : nil;
    if (expected.length < 64 || ![expected isEqualToString:offered]) {
        zxAppendRuntimeLog(@"ZXTouch: ignored a runner registration with the wrong secret.");
        return;
    }

    CFWriteStreamRef previousStream = NULL;
    NSArray<ZXRunnerJob *> *orphaned = nil;
    BOOL registered = NO;

    // Coordinate replacement with outgoing sends (lock order: gRunnerWriteLock
    // -> gRunnerLock) so an in-flight RUN cannot be sent to a retired runner
    // after its jobs are marked failed, and close the replaced runner so it
    // terminates any abandoned child process groups.
    [gRunnerWriteLock lock];
    [gRunnerLock lock];
    if (zxSocketClientIsOpen(stream)) {
        if (gRunnerStream != stream) {
            previousStream = gRunnerStream;
            gRunnerStream = (CFWriteStreamRef)CFRetain(stream);
            gRunnerSupportsCapture = NO;
            if (previousStream) {
                orphaned = gRunnerJobs.allValues;
                for (ZXRunnerJob *job in orphaned) {
                    if (!job.finished) {
                        job.status = -1;
                        if (job.capture) {
                            job.captureStatus = ZX_SHELL_STATUS_RUNNER_ERROR;
                            job.errorMessage = @"zxtouch-runner reconnected while running command";
                        }
                        job.finished = YES;
                    }
                }
            }
        }
        registered = YES;
    }
    [gRunnerLock unlock];

    if (previousStream) {
        zxSocketCloseClient(previousStream);
    }
    [gRunnerWriteLock unlock];

    if (previousStream) {
        CFRelease(previousStream);
    }
    for (ZXRunnerJob *job in orphaned) {
        dispatch_semaphore_signal(job.signal);
    }
    if (registered) {
        NSLog(@"com.zjx.springboard: zxtouch-runner connected.");
    }
}

static NSData *zxDecodeOptionalBase64(NSString *encoded, BOOL *ok)
{
    if (ok) *ok = YES;
    if (!encoded || encoded.length == 0) {
        return [NSData data];
    }
    NSData *decoded = [[NSData alloc] initWithBase64EncodedString:encoded options:0];
    if (!decoded) {
        if (ok) *ok = NO;
        return nil;
    }
    return decoded;
}

void zxRunnerHandleEvent(const char *payload, CFWriteStreamRef stream)
{
    zxRunnerInit();
    if (!payload) return;

    NSString *payloadStr = [NSString stringWithUTF8String:payload];
    if (!payloadStr) return;

    NSArray<NSString *> *parts = [payloadStr componentsSeparatedByString:@";;"];
    if (parts.count < 2) return;

    NSString *eventType = parts[0];

    if ([eventType isEqualToString:@"CAPS"]) {
        NSArray<NSString *> *caps = [parts[1] componentsSeparatedByString:@","];
        BOOL supportsCapture = [caps containsObject:@"capture_v1"];
        [gRunnerLock lock];
        if (stream == gRunnerStream) {
            gRunnerSupportsCapture = supportsCapture;
        }
        [gRunnerLock unlock];
        return;
    }

    if ([eventType isEqualToString:@"CAPDONE"] && parts.count == 5) {
        NSNumber *jobId = @([parts[1] longLongValue]);
        int exitCode = [parts[2] intValue];
        BOOL outOK = NO, errOK = NO;
        NSData *outData = zxDecodeOptionalBase64(parts[3], &outOK);
        NSData *errData = zxDecodeOptionalBase64(parts[4], &errOK);

        ZXRunnerJob *job = nil;
        [gRunnerLock lock];
        if (stream == gRunnerStream) {
            ZXRunnerJob *candidate = gRunnerJobs[jobId];
            if (candidate && candidate.capture && !candidate.finished) {
                job = candidate;
                if (outOK && errOK) {
                    job.captureStatus = ZX_SHELL_STATUS_OK;
                    job.status = exitCode;
                    job.stdoutData = outData;
                    job.stderrData = errData;
                } else {
                    job.captureStatus = ZX_SHELL_STATUS_RUNNER_ERROR;
                    job.status = -1;
                    job.errorMessage = @"Malformed output payload from zxtouch-runner";
                }
                job.finished = YES;
            }
        }
        [gRunnerLock unlock];

        if (job) dispatch_semaphore_signal(job.signal);
        return;
    }

    if ([eventType isEqualToString:@"CAPFAIL"] && parts.count == 4) {
        NSNumber *jobId = @([parts[1] longLongValue]);
        NSString *kind = parts[2];
        BOOL msgOK = NO;
        NSData *msgData = zxDecodeOptionalBase64(parts[3], &msgOK);
        NSString *msg = (msgOK && msgData.length > 0)
            ? [[NSString alloc] initWithData:msgData encoding:NSUTF8StringEncoding]
            : nil;

        ZXShellCaptureStatus capStatus = ZX_SHELL_STATUS_RUNNER_ERROR;
        if ([kind isEqualToString:@"TIMEOUT"]) {
            capStatus = ZX_SHELL_STATUS_TIMEOUT;
            if (!msg.length) msg = @"Shell command timed out";
        } else if ([kind isEqualToString:@"CANCELLED"]) {
            capStatus = ZX_SHELL_STATUS_CANCELLED;
            if (!msg.length) msg = @"Shell command cancelled";
        } else if ([kind isEqualToString:@"SPAWN"]) {
            capStatus = ZX_SHELL_STATUS_SPAWN_ERROR;
            if (!msg.length) msg = @"zxtouch-runner could not start the shell";
        } else {
            if (!msg.length) msg = @"zxtouch-runner failed to execute shell command";
        }

        ZXRunnerJob *job = nil;
        [gRunnerLock lock];
        if (stream == gRunnerStream) {
            ZXRunnerJob *candidate = gRunnerJobs[jobId];
            if (candidate && candidate.capture && !candidate.finished) {
                job = candidate;
                job.captureStatus = capStatus;
                job.status = -1;
                job.errorMessage = msg;
                job.finished = YES;
            }
        }
        [gRunnerLock unlock];

        if (job) dispatch_semaphore_signal(job.signal);
        return;
    }

    if (parts.count != 3) return;

    NSNumber *jobId = @([parts[1] longLongValue]);
    int value = [parts[2] intValue];

    ZXRunnerJob *job = nil;
    [gRunnerLock lock];
    // Only the registered runner may report on jobs. Anyone else on port 6000
    // could otherwise fake a script finishing.
    if (stream == gRunnerStream) {
        ZXRunnerJob *candidate = gRunnerJobs[jobId];
        if (candidate && !candidate.finished) {
            if ([eventType isEqualToString:@"STARTED"]) {
                candidate.pid = value;
                job = candidate;
            } else if ([eventType isEqualToString:@"DONE"] && !candidate.capture) {
                candidate.status = value;
                candidate.finished = YES;
                job = candidate;
            } else if ([eventType isEqualToString:@"FAILED"]) {
                candidate.status = -1;
                if (candidate.capture) {
                    candidate.captureStatus = ZX_SHELL_STATUS_SPAWN_ERROR;
                    candidate.errorMessage = [NSString stringWithFormat:
                        @"zxtouch-runner could not start the shell: %s", strerror(value)];
                }
                candidate.finished = YES;
                job = candidate;
            }
        }
    }
    [gRunnerLock unlock];

    if (job && [eventType isEqualToString:@"FAILED"]) {
        zxAppendRuntimeLog([NSString stringWithFormat:
            @"ZXTouch: zxtouch-runner could not start the shell: %s", strerror(value)]);
    }
    if (job) dispatch_semaphore_signal(job.signal);
}

void zxRunnerStreamClosed(CFWriteStreamRef stream)
{
    zxRunnerInit();

    NSArray<ZXRunnerJob *> *orphaned = nil;
    CFWriteStreamRef closedStream = NULL;
    [gRunnerLock lock];
    if (stream && stream == gRunnerStream) {
        closedStream = gRunnerStream;
        gRunnerStream = NULL;
        gRunnerSupportsCapture = NO;
        orphaned = gRunnerJobs.allValues;
        for (ZXRunnerJob *job in orphaned) {
            if (!job.finished) {
                job.status = -1;
                if (job.capture) {
                    job.captureStatus = ZX_SHELL_STATUS_RUNNER_ERROR;
                    job.errorMessage = @"zxtouch-runner disconnected while running command";
                }
                job.finished = YES;
            }
        }
    }
    [gRunnerLock unlock];

    if (closedStream) {
        CFRelease(closedStream);
    }

    // The runner kills its children when it loses us. Release anyone waiting
    // rather than leaving a script thread blocked forever.
    for (ZXRunnerJob *job in orphaned) dispatch_semaphore_signal(job.signal);
}

BOOL zxRunnerWaitAvailable(double seconds)
{
    zxRunnerInit();
    NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:seconds];
    for (;;) {
        [gRunnerLock lock];
        BOOL available = gRunnerStream != NULL;
        [gRunnerLock unlock];
        if (available) return YES;
        if ([deadline timeIntervalSinceNow] <= 0) return NO;
        // Right after a respring the runner may still be reconnecting.
        usleep(100 * 1000);
    }
}

int zxRunnerRunCommand(const char *command, pid_t *processGroup, volatile sig_atomic_t *cancelRequested)
{
    zxRunnerInit();
    if (processGroup) *processGroup = 0;
    if (!command) return -1;

    ZXRunnerJob *job = [ZXRunnerJob new];
    job.signal = dispatch_semaphore_create(0);

    [gRunnerLock lock];
    CFWriteStreamRef stream = gRunnerStream ? (CFWriteStreamRef)CFRetain(gRunnerStream) : NULL;
    long long jobId = ++gRunnerNextJob;
    if (stream) gRunnerJobs[@(jobId)] = job;
    [gRunnerLock unlock];
    if (!stream) return -1;

    NSString *encoded = [[NSData dataWithBytes:command length:strlen(command)] base64EncodedStringWithOptions:0];
    if (!zxRunnerSend(stream, [NSString stringWithFormat:@"RUN;;%lld;;%@", jobId, encoded])) {
        [gRunnerLock lock];
        [gRunnerJobs removeObjectForKey:@(jobId)];
        [gRunnerLock unlock];
        CFRelease(stream);
        return -1;
    }

    BOOL killSent = NO;
    for (;;) {
        dispatch_semaphore_wait(job.signal, dispatch_time(DISPATCH_TIME_NOW, 250 * NSEC_PER_MSEC));

        [gRunnerLock lock];
        pid_t pid = job.pid;
        BOOL finished = job.finished;
        int status = job.status;
        if (finished) [gRunnerJobs removeObjectForKey:@(jobId)];
        [gRunnerLock unlock];

        if (processGroup) *processGroup = finished ? 0 : pid;
        if (finished) {
            CFRelease(stream);
            return status;
        }

        // ScriptPlayer's stop sets cancelRequested and also tries kill() itself,
        // which a sandboxed SpringBoard may not be allowed to do to a process
        // the runner started. Ask the runner, which owns that group.
        if (cancelRequested && *cancelRequested && pid > 0 && !killSent) {
            zxRunnerSend(stream, [NSString stringWithFormat:@"KILL;;%d", pid]);
            killSent = YES;
        }
    }
}

static uint8_t *zxCopyNSDataBytes(NSData *data, size_t *outLen)
{
    if (outLen) *outLen = 0;
    if (!data || data.length == 0) return NULL;
    uint8_t *buf = (uint8_t *)malloc(data.length);
    if (!buf) return NULL;
    memcpy(buf, data.bytes, data.length);
    if (outLen) *outLen = data.length;
    return buf;
}

BOOL zxRunnerRunCommandWithOutput(const char *command,
                                  int timeoutMs,
                                  size_t maxOutputBytes,
                                  volatile sig_atomic_t *cancelRequested,
                                  ZXShellCaptureResult *result)
{
    zxRunnerInit();
    if (!result) return NO;
    zxShellCaptureResultInit(result);
    if (!command) {
        result->status = ZX_SHELL_STATUS_SPAWN_ERROR;
        snprintf(result->errorMessage, sizeof(result->errorMessage), "Missing shell command");
        return YES;
    }

    int effectiveTimeout = (timeoutMs != 0) ? timeoutMs : ZX_SHELL_CAPTURE_DEFAULT_TIMEOUT_MS;
    size_t effectiveMaxOutput = (maxOutputBytes > 0) ? maxOutputBytes : (size_t)ZX_SHELL_CAPTURE_DEFAULT_MAX_OUTPUT;

    // Right after registration, 41CAPS;;capture_v1 arrives on the next line.
    // Give it a brief window so a newly connected runner isn't misclassified as legacy.
    NSDate *capsDeadline = [NSDate dateWithTimeIntervalSinceNow:0.3];
    BOOL supportsCapture = NO;
    for (;;) {
        [gRunnerLock lock];
        BOOL connected = gRunnerStream != NULL;
        supportsCapture = gRunnerSupportsCapture;
        [gRunnerLock unlock];
        if (!connected) return NO;
        if (supportsCapture || [capsDeadline timeIntervalSinceNow] <= 0) break;
        usleep(20 * 1000);
    }

    if (!supportsCapture) {
        result->status = ZX_SHELL_STATUS_RUNNER_ERROR;
        result->exitCode = -1;
        snprintf(result->errorMessage, sizeof(result->errorMessage),
                 "zxtouch-runner does not support output capture; reinstall ZXTouch");
        return YES;
    }

    ZXRunnerJob *job = [ZXRunnerJob new];
    job.signal = dispatch_semaphore_create(0);
    job.capture = YES;
    job.captureStatus = ZX_SHELL_STATUS_RUNNER_ERROR;

    long long jobId = 0;
    [gRunnerLock lock];
    CFWriteStreamRef retainedStream = NULL;
    if (gRunnerStream && gRunnerSupportsCapture) {
        retainedStream = (CFWriteStreamRef)CFRetain(gRunnerStream);
        jobId = ++gRunnerNextJob;
        gRunnerJobs[@(jobId)] = job;
    }
    [gRunnerLock unlock];
    if (!retainedStream) return NO;
    // Held until this call returns: the runner can disconnect at any point
    // below, and the socket server frees the stream when it does.
    CFWriteStreamRef stream = (CFWriteStreamRef)CFAutorelease(retainedStream);

    NSString *encoded = [[NSData dataWithBytes:command length:strlen(command)] base64EncodedStringWithOptions:0];
    NSString *request = [NSString stringWithFormat:@"RUNCAP;;%lld;;%d;;%zu;;%@",
                         jobId, effectiveTimeout, effectiveMaxOutput, encoded];
    if (!zxRunnerSend(stream, request)) {
        [gRunnerLock lock];
        [gRunnerJobs removeObjectForKey:@(jobId)];
        [gRunnerLock unlock];
        result->status = ZX_SHELL_STATUS_RUNNER_ERROR;
        result->exitCode = -1;
        snprintf(result->errorMessage, sizeof(result->errorMessage),
                 "Failed to send shell command to zxtouch-runner");
        return YES;
    }

    BOOL killSent = NO;
    NSDate *safetyDeadline = (effectiveTimeout > 0)
        ? [NSDate dateWithTimeIntervalSinceNow:((double)effectiveTimeout / 1000.0) + 5.0]
        : nil;

    for (;;) {
        dispatch_semaphore_wait(job.signal, dispatch_time(DISPATCH_TIME_NOW, 100 * NSEC_PER_MSEC));

        [gRunnerLock lock];
        pid_t pid = job.pid;
        BOOL finished = job.finished;
        ZXShellCaptureStatus capStatus = job.captureStatus;
        int exitCode = job.status;
        NSData *outData = job.stdoutData;
        NSData *errData = job.stderrData;
        NSString *errMsg = job.errorMessage;
        if (finished) [gRunnerJobs removeObjectForKey:@(jobId)];
        [gRunnerLock unlock];

        if (finished) {
            result->status = capStatus;
            result->exitCode = (capStatus == ZX_SHELL_STATUS_OK) ? exitCode : -1;
            result->stdoutBytes = zxCopyNSDataBytes(outData, &result->stdoutLength);
            result->stderrBytes = zxCopyNSDataBytes(errData, &result->stderrLength);
            if (errMsg.length > 0) {
                strlcpy(result->errorMessage, errMsg.UTF8String, sizeof(result->errorMessage));
            }
            return YES;
        }

        if (cancelRequested && *cancelRequested) {
            if (pid > 0 && !killSent) {
                zxRunnerSend(stream, [NSString stringWithFormat:@"KILL;;%d", pid]);
                killSent = YES;
            }
            [gRunnerLock lock];
            [gRunnerJobs removeObjectForKey:@(jobId)];
            [gRunnerLock unlock];
            result->status = ZX_SHELL_STATUS_CANCELLED;
            result->exitCode = -1;
            snprintf(result->errorMessage, sizeof(result->errorMessage), "Shell command cancelled");
            return YES;
        }

        if (safetyDeadline && [safetyDeadline timeIntervalSinceNow] <= 0) {
            if (pid > 0 && !killSent) {
                zxRunnerSend(stream, [NSString stringWithFormat:@"KILL;;%d", pid]);
                killSent = YES;
            }
            [gRunnerLock lock];
            [gRunnerJobs removeObjectForKey:@(jobId)];
            [gRunnerLock unlock];
            result->status = ZX_SHELL_STATUS_TIMEOUT;
            result->exitCode = -1;
            snprintf(result->errorMessage, sizeof(result->errorMessage), "Shell command timed out");
            return YES;
        }
    }
}
