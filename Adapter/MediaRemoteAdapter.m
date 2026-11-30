// MediaRemoteAdapter.m
// Loaded into /usr/bin/perl (an Apple platform binary) so MediaRemote treats the
// caller as trusted. Streams now-playing state to stdout as JSON lines and reads
// commands from stdin. Exits when stdin closes (parent app quit).
#import <Foundation/Foundation.h>
#import <dlfcn.h>
#import <signal.h>
#import <unistd.h>

typedef void (*MRGetInfo_t)(dispatch_queue_t, void (^)(CFDictionaryRef));
typedef void (*MRGetBool_t)(dispatch_queue_t, void (^)(Boolean));
typedef void (*MRGetPID_t)(dispatch_queue_t, void (^)(int));
typedef void (*MRRegister_t)(dispatch_queue_t);
typedef Boolean (*MRSend_t)(int, CFDictionaryRef);
typedef void (*MRSetElapsed_t)(double);

static MRGetInfo_t pGetInfo;
static MRGetBool_t pIsPlaying;
static MRGetPID_t pGetPID;
static MRSend_t pSend;
static MRSetElapsed_t pSetElapsed;
static BOOL pending = NO;
static NSString *lastArtKey = @"";
static NSMutableData *inBuf;
static dispatch_source_t stdinSource, heartbeat;

static void writeLine(NSDictionary *d) {
    NSData *json = [NSJSONSerialization dataWithJSONObject:d options:0 error:nil];
    if (!json) return;
    fwrite(json.bytes, 1, json.length, stdout);
    fputc('\n', stdout);
    fflush(stdout);
}

static void copyKey(NSDictionary *info, NSString *key, NSMutableDictionary *o, NSString *outKey, Class cls) {
    id v = info[key];
    if ([v isKindOfClass:cls]) o[outKey] = v;
}

static void emitNow(void) {
    dispatch_queue_t q = dispatch_get_main_queue();
    pGetInfo(q, ^(CFDictionaryRef cfInfo) {
        NSDictionary *info = (__bridge NSDictionary *)cfInfo;
        pIsPlaying(q, ^(Boolean playing) {
            pGetPID(q, ^(int pid) {
                NSMutableDictionary *o = [NSMutableDictionary dictionary];
                o[@"playing"] = @(playing ? YES : NO);
                o[@"pid"] = @(pid);
                if (info.count) {
                    copyKey(info, @"kMRMediaRemoteNowPlayingInfoTitle", o, @"title", NSString.class);
                    copyKey(info, @"kMRMediaRemoteNowPlayingInfoArtist", o, @"artist", NSString.class);
                    copyKey(info, @"kMRMediaRemoteNowPlayingInfoAlbum", o, @"album", NSString.class);
                    copyKey(info, @"kMRMediaRemoteNowPlayingInfoDuration", o, @"duration", NSNumber.class);
                    copyKey(info, @"kMRMediaRemoteNowPlayingInfoElapsedTime", o, @"elapsed", NSNumber.class);
                    copyKey(info, @"kMRMediaRemoteNowPlayingInfoPlaybackRate", o, @"rate", NSNumber.class);
                    id ts = info[@"kMRMediaRemoteNowPlayingInfoTimestamp"];
                    if ([ts isKindOfClass:NSDate.class]) o[@"timestamp"] = @([(NSDate *)ts timeIntervalSince1970]);
                    NSData *art = info[@"kMRMediaRemoteNowPlayingInfoArtworkData"];
                    NSString *key = @"";
                    if ([art isKindOfClass:NSData.class] && art.length)
                        key = [NSString stringWithFormat:@"%lu-%lu", (unsigned long)art.length, (unsigned long)art.hash];
                    o[@"artKey"] = key;
                    if (key.length && ![key isEqualToString:lastArtKey])
                        o[@"artwork"] = [art base64EncodedStringWithOptions:0];
                    lastArtKey = key;
                } else {
                    lastArtKey = @"";
                }
                writeLine(o);
            });
        });
    });
}

static void scheduleEmit(void) {
    if (pending) return;
    pending = YES;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 50 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
        pending = NO;
        emitNow();
    });
}

static void handleLine(NSString *line) {
    NSArray *parts = [line componentsSeparatedByString:@" "];
    if (parts.count == 0) return;
    NSString *cmd = parts[0];
    if ([cmd isEqualToString:@"c"] && parts.count > 1) {
        pSend([parts[1] intValue], NULL);
    } else if ([cmd isEqualToString:@"s"] && parts.count > 1 && pSetElapsed) {
        pSetElapsed([parts[1] doubleValue]);
    }
    scheduleEmit();
}

static void startStdin(void) {
    inBuf = [NSMutableData data];
    stdinSource = dispatch_source_create(DISPATCH_SOURCE_TYPE_READ, STDIN_FILENO, 0, dispatch_get_main_queue());
    dispatch_source_set_event_handler(stdinSource, ^{
        char tmp[512];
        ssize_t n = read(STDIN_FILENO, tmp, sizeof tmp);
        if (n <= 0) exit(0);
        [inBuf appendBytes:tmp length:(NSUInteger)n];
        while (1) {
            NSRange r = [inBuf rangeOfData:[NSData dataWithBytes:"\n" length:1] options:0 range:NSMakeRange(0, inBuf.length)];
            if (r.location == NSNotFound) break;
            NSString *line = [[NSString alloc] initWithData:[inBuf subdataWithRange:NSMakeRange(0, r.location)] encoding:NSUTF8StringEncoding];
            [inBuf replaceBytesInRange:NSMakeRange(0, r.location + 1) withBytes:NULL length:0];
            if (line.length) handleLine(line);
        }
    });
    dispatch_resume(stdinSource);
}

static NSString *constant(void *h, const char *sym) {
    CFStringRef *p = (CFStringRef *)dlsym(h, sym);
    return p && *p ? (__bridge NSString *)*p : [NSString stringWithUTF8String:sym];
}

__attribute__((visibility("default"))) void island_adapter_run(void) {
    signal(SIGPIPE, SIG_DFL);
    void *h = dlopen("/System/Library/PrivateFrameworks/MediaRemote.framework/MediaRemote", RTLD_NOW);
    if (!h) { fprintf(stderr, "MediaRemote unavailable\n"); exit(2); }
    pGetInfo = (MRGetInfo_t)dlsym(h, "MRMediaRemoteGetNowPlayingInfo");
    pIsPlaying = (MRGetBool_t)dlsym(h, "MRMediaRemoteGetNowPlayingApplicationIsPlaying");
    pGetPID = (MRGetPID_t)dlsym(h, "MRMediaRemoteGetNowPlayingApplicationPID");
    pSend = (MRSend_t)dlsym(h, "MRMediaRemoteSendCommand");
    pSetElapsed = (MRSetElapsed_t)dlsym(h, "MRMediaRemoteSetElapsedTime");
    MRRegister_t reg = (MRRegister_t)dlsym(h, "MRMediaRemoteRegisterForNowPlayingNotifications");
    if (!pGetInfo || !pIsPlaying || !pGetPID || !pSend || !reg) { fprintf(stderr, "MediaRemote symbols missing\n"); exit(3); }

    reg(dispatch_get_main_queue());
    const char *names[] = {
        "kMRMediaRemoteNowPlayingInfoDidChangeNotification",
        "kMRMediaRemoteNowPlayingApplicationIsPlayingDidChangeNotification",
        "kMRMediaRemoteNowPlayingApplicationDidChangeNotification",
    };
    for (int i = 0; i < 3; i++) {
        [[NSNotificationCenter defaultCenter] addObserverForName:constant(h, names[i]) object:nil queue:nil
                                                      usingBlock:^(NSNotification *n) { scheduleEmit(); }];
    }
    startStdin();

    // Heartbeat corrects drift for apps that skip notifications. JSON only, no artwork.
    heartbeat = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, dispatch_get_main_queue());
    dispatch_source_set_timer(heartbeat, dispatch_time(DISPATCH_TIME_NOW, 3 * NSEC_PER_SEC), 3 * NSEC_PER_SEC, NSEC_PER_SEC / 2);
    dispatch_source_set_event_handler(heartbeat, ^{ scheduleEmit(); });
    dispatch_resume(heartbeat);

    emitNow();
    CFRunLoopRun();
}
