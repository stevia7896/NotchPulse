#import <Foundation/Foundation.h>
#import <dlfcn.h>

typedef void (*MRRegisterFn)(dispatch_queue_t);
typedef void (*MRGetInfoFn)(dispatch_queue_t, void (^)(CFDictionaryRef));
typedef void (*MRGetPlayingFn)(dispatch_queue_t, void (^)(Boolean));
typedef void (*MRGetClientFn)(dispatch_queue_t, void (^)(id));
typedef NSString *(*MRClientGetStrFn)(id);
typedef Boolean (*MRSendCmdFn)(uint32_t, CFDictionaryRef);
typedef void (*MRSetElapsedFn)(double);

static void *gHandle = NULL;
static MRRegisterFn gRegister = NULL;
static MRGetInfoFn gGetInfo = NULL;
static MRGetPlayingFn gGetPlaying = NULL;
static MRGetClientFn gGetClient = NULL;
static MRClientGetStrFn gGetBundleID = NULL;
static MRClientGetStrFn gGetDisplayName = NULL;
static MRSendCmdFn gSendCmd = NULL;
static MRSetElapsedFn gSetElapsed = NULL;

static dispatch_queue_t gWorkQueue = NULL;
static dispatch_source_t gDebounceTimer = NULL;
static NSString *gLastArtworkHash = nil;
static NSString *gLastTrackKey = nil;

static void emitSnapshot(BOOL forceArtwork) {
    if (!gGetInfo || !gGetPlaying) return;

    dispatch_group_t group = dispatch_group_create();
    __block NSDictionary *infoDict = nil;
    __block BOOL isPlaying = NO;
    __block NSString *bundleId = @"";
    __block NSString *appName = @"";

    dispatch_group_enter(group);
    gGetInfo(gWorkQueue, ^(CFDictionaryRef info) {
        if (info) {
            infoDict = [(__bridge NSDictionary *)info copy];
        }
        dispatch_group_leave(group);
    });

    dispatch_group_enter(group);
    gGetPlaying(gWorkQueue, ^(Boolean playing) {
        isPlaying = playing ? YES : NO;
        dispatch_group_leave(group);
    });

    if (gGetClient) {
        dispatch_group_enter(group);
        gGetClient(gWorkQueue, ^(id client) {
            if (client) {
                if (gGetBundleID) {
                    NSString *b = gGetBundleID(client);
                    if (b) bundleId = [b copy];
                }
                if (gGetDisplayName) {
                    NSString *n = gGetDisplayName(client);
                    if (n) appName = [n copy];
                }
            }
            dispatch_group_leave(group);
        });
    }

    dispatch_group_notify(group, gWorkQueue, ^{
        @autoreleasepool {
            NSMutableDictionary *out = [NSMutableDictionary dictionary];
            NSString *title = [infoDict[@"kMRMediaRemoteNowPlayingInfoTitle"] isKindOfClass:[NSString class]]
                ? infoDict[@"kMRMediaRemoteNowPlayingInfoTitle"] : @"";
            NSString *artist = [infoDict[@"kMRMediaRemoteNowPlayingInfoArtist"] isKindOfClass:[NSString class]]
                ? infoDict[@"kMRMediaRemoteNowPlayingInfoArtist"] : @"";
            NSString *album = [infoDict[@"kMRMediaRemoteNowPlayingInfoAlbum"] isKindOfClass:[NSString class]]
                ? infoDict[@"kMRMediaRemoteNowPlayingInfoAlbum"] : @"";
            double duration = [infoDict[@"kMRMediaRemoteNowPlayingInfoDuration"] isKindOfClass:[NSNumber class]]
                ? [infoDict[@"kMRMediaRemoteNowPlayingInfoDuration"] doubleValue] : 0.0;
            double elapsed = [infoDict[@"kMRMediaRemoteNowPlayingInfoElapsedTime"] isKindOfClass:[NSNumber class]]
                ? [infoDict[@"kMRMediaRemoteNowPlayingInfoElapsedTime"] doubleValue] : 0.0;
            double rate = [infoDict[@"kMRMediaRemoteNowPlayingInfoPlaybackRate"] isKindOfClass:[NSNumber class]]
                ? [infoDict[@"kMRMediaRemoteNowPlayingInfoPlaybackRate"] doubleValue] : (isPlaying ? 1.0 : 0.0);

            // Adjust elapsed time using info timestamp when playing
            NSDate *ts = [infoDict[@"kMRMediaRemoteNowPlayingInfoTimestamp"] isKindOfClass:[NSDate class]]
                ? infoDict[@"kMRMediaRemoteNowPlayingInfoTimestamp"] : nil;
            if (isPlaying && rate > 0.0 && ts != nil) {
                double delta = [[NSDate date] timeIntervalSinceDate:ts];
                if (delta > 0 && delta < 36000) {
                    elapsed += delta * rate;
                }
            }
            if (duration > 0 && elapsed > duration) {
                elapsed = duration;
            }

            out[@"title"] = title;
            out[@"artist"] = artist;
            out[@"album"] = album;
            out[@"duration"] = @(duration);
            out[@"elapsedTime"] = @(elapsed);
            out[@"isPlaying"] = @(isPlaying);
            out[@"bundleId"] = bundleId ?: @"";
            out[@"appName"] = appName ?: @"";

            NSString *trackKey = [NSString stringWithFormat:@"%@|%@", bundleId ?: @"", title ?: @""];
            BOOL sameTrack = (gLastTrackKey != nil && [trackKey isEqualToString:gLastTrackKey]);
            gLastTrackKey = trackKey;

            NSData *artData = [infoDict[@"kMRMediaRemoteNowPlayingInfoArtworkData"] isKindOfClass:[NSData class]]
                ? infoDict[@"kMRMediaRemoteNowPlayingInfoArtworkData"] : nil;
            if (artData && artData.length > 0) {
                NSString *artId = [infoDict[@"kMRMediaRemoteNowPlayingInfoArtworkIdentifier"] isKindOfClass:[NSString class]]
                    ? infoDict[@"kMRMediaRemoteNowPlayingInfoArtworkIdentifier"] : nil;
                NSUInteger prefixLen = MIN((NSUInteger)64, artData.length);
                NSData *prefix = [artData subdataWithRange:NSMakeRange(0, prefixLen)];
                NSString *hash = artId ?: [NSString stringWithFormat:@"%lu-%@", (unsigned long)artData.length, [prefix base64EncodedStringWithOptions:0]];
                if (forceArtwork || ![hash isEqualToString:gLastArtworkHash]) {
                    gLastArtworkHash = hash;
                    out[@"artworkBase64"] = [artData base64EncodedStringWithOptions:0];
                } else {
                    out[@"artworkUnchanged"] = @YES;
                }
            } else if (title.length == 0 || !sameTrack) {
                // Only clear artwork when playback stopped or switched to a different track;
                // browsers often omit artworkData momentarily on pause!
                gLastArtworkHash = nil;
                out[@"artworkCleared"] = @YES;
            } else {
                out[@"artworkUnchanged"] = @YES;
            }

            NSData *json = [NSJSONSerialization dataWithJSONObject:out options:0 error:nil];
            if (json) {
                fwrite(json.bytes, 1, json.length, stdout);
                fputc('\n', stdout);
                fflush(stdout);
            }
        }
    });
}

static void scheduleEmit(BOOL forceArtwork) {
    dispatch_async(gWorkQueue, ^{
        if (gDebounceTimer) {
            dispatch_source_cancel(gDebounceTimer);
            gDebounceTimer = NULL;
        }
        gDebounceTimer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, gWorkQueue);
        dispatch_source_set_timer(gDebounceTimer, dispatch_time(DISPATCH_TIME_NOW, (int64_t)(60 * NSEC_PER_MSEC)), DISPATCH_TIME_FOREVER, 10 * NSEC_PER_MSEC);
        dispatch_source_set_event_handler(gDebounceTimer, ^{
            if (gDebounceTimer) {
                dispatch_source_cancel(gDebounceTimer);
                gDebounceTimer = NULL;
            }
            emitSnapshot(forceArtwork);
        });
        dispatch_resume(gDebounceTimer);
    });
}

void run_media_bridge(void) {
    @autoreleasepool {
        gHandle = dlopen("/System/Library/PrivateFrameworks/MediaRemote.framework/MediaRemote", RTLD_LAZY);
        if (!gHandle) return;

        gRegister = (MRRegisterFn)dlsym(gHandle, "MRMediaRemoteRegisterForNowPlayingNotifications");
        gGetInfo = (MRGetInfoFn)dlsym(gHandle, "MRMediaRemoteGetNowPlayingInfo");
        gGetPlaying = (MRGetPlayingFn)dlsym(gHandle, "MRMediaRemoteGetNowPlayingApplicationIsPlaying");
        gGetClient = (MRGetClientFn)dlsym(gHandle, "MRMediaRemoteGetNowPlayingClient");
        gGetBundleID = (MRClientGetStrFn)dlsym(gHandle, "MRNowPlayingClientGetBundleIdentifier");
        gGetDisplayName = (MRClientGetStrFn)dlsym(gHandle, "MRNowPlayingClientGetDisplayName");
        gSendCmd = (MRSendCmdFn)dlsym(gHandle, "MRMediaRemoteSendCommand");
        gSetElapsed = (MRSetElapsedFn)dlsym(gHandle, "MRMediaRemoteSetElapsedTime");

        gWorkQueue = dispatch_queue_create("com.notchpulse.mediabridge", DISPATCH_QUEUE_SERIAL);

        if (gRegister) {
            gRegister(gWorkQueue);
        }

        NSNotificationCenter *nc = [NSNotificationCenter defaultCenter];
        NSArray *names = @[
            @"kMRMediaRemoteNowPlayingInfoDidChangeNotification",
            @"kMRMediaRemoteNowPlayingApplicationIsPlayingDidChangeNotification",
            @"kMRMediaRemoteNowPlayingApplicationDidChangeNotification",
            @"kMRMediaRemoteNowPlayingApplicationClientStateDidChange"
        ];
        for (NSString *name in names) {
            [nc addObserverForName:name object:nil queue:nil usingBlock:^(NSNotification *note) {
                scheduleEmit(NO);
            }];
        }

        // Initial snapshot
        emitSnapshot(YES);

        // Read commands from stdin on a background thread; exit cleanly on EOF (parent closed)
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INTERACTIVE, 0), ^{
            char buf[512];
            while (fgets(buf, sizeof(buf), stdin) != NULL) {
                @autoreleasepool {
                    NSString *line = [[NSString stringWithUTF8String:buf] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
                    if ([line isEqualToString:@"playpause"]) {
                        if (gSendCmd) gSendCmd(2, NULL); // kMRTogglePlayPause
                    } else if ([line isEqualToString:@"next"]) {
                        if (gSendCmd) gSendCmd(4, NULL); // kMRNextTrack
                    } else if ([line isEqualToString:@"prev"]) {
                        if (gSendCmd) gSendCmd(5, NULL); // kMRPreviousTrack
                    } else if ([line hasPrefix:@"seek "]) {
                        double sec = [[line substringFromIndex:5] doubleValue];
                        if (gSetElapsed) gSetElapsed(sec);
                    } else if ([line isEqualToString:@"refresh"]) {
                        emitSnapshot(YES);
                    }
                }
            }
            // Parent exited -> terminate cleanly
            exit(0);
        });

        [[NSRunLoop mainRunLoop] run];
    }
}
