//
//  NotchIslandQueue.m
//
//  Reads the Now Playing app's queue ("Up Next") and plays an item from it,
//  through MediaRemote. Since macOS 15.4 MediaRemote answers only Apple's own
//  processes, so this is a Mach-O bundle loaded by the system `perl`, the way
//  mediaremote-adapter.pl loads MediaRemoteAdapter.framework; the app runs
//  `notchisland-queue.pl`, which calls the functions below.
//
//  The functions take no arguments (perl installs them as XSUBs); they read
//  their parameters from the environment and print one line of JSON.
//
//  Build with scripts/build-queue-helper.sh.
//

#import <Foundation/Foundation.h>
#import <dlfcn.h>

typedef void (*RequestQueueFunction)(id request, id client, id origin, dispatch_queue_t queue,
                                     void (^completion)(id playbackQueue, NSError *error));
typedef Boolean (*SendCommandFunction)(uint32_t command, CFDictionaryRef options);

static const uint32_t kPlayItemInPlaybackQueue = 131;

static void *mediaRemote(void) {
    static void *handle;
    if (!handle) handle = dlopen("/System/Library/PrivateFrameworks/MediaRemote.framework/MediaRemote", RTLD_NOW);
    return handle;
}

static void printJSON(id object) {
    NSData *data = [NSJSONSerialization dataWithJSONObject:object options:0 error:nil];
    if (data) {
        fwrite(data.bytes, 1, data.length, stdout);
        fputc('\n', stdout);
    }
    fflush(stdout);
}

static id value(id object, NSString *key) {
    @try { return [object valueForKey:key]; } @catch (id exception) { return nil; }
}

static NSString *string(id object, NSString *key) {
    id result = value(object, key);
    return [result isKindOfClass:NSString.class] ? result : nil;
}

/// NI_QUEUE_LENGTH: how many items from the playing one on (default 25).
/// NI_QUEUE_ARTWORK: thumbnail size in pixels, 0 for none (default 96).
/// Prints {"location": n, "items": [{"id", "title", "artist", "album",
/// "duration", "artwork" (base64)}]}, or {"error": "..."}.
__attribute__((visibility("default")))
void queue_get_env(void *perl, void *cv) {
    @autoreleasepool {
        RequestQueueFunction request = (RequestQueueFunction)dlsym(mediaRemote(), "MRMediaRemoteRequestNowPlayingPlaybackQueue");
        Class requestClass = NSClassFromString(@"MRPlaybackQueueRequest");
        if (!request || !requestClass) { printJSON(@{@"error": @"unavailable"}); return; }

        const char *lengthText = getenv("NI_QUEUE_LENGTH");
        const char *artworkText = getenv("NI_QUEUE_ARTWORK");
        long length = lengthText ? MAX(1, MIN(100, atol(lengthText))) : 25;
        long artwork = artworkText ? MAX(0, MIN(600, atol(artworkText))) : 96;

        id queueRequest = [[requestClass alloc] init];
        @try {
            [queueRequest setValue:@0 forKey:@"location"];
            [queueRequest setValue:@(length) forKey:@"length"];
            [queueRequest setValue:@YES forKey:@"includeMetadata"];
            if (artwork > 0) {
                [queueRequest setValue:@(artwork) forKey:@"artworkWidth"];
                [queueRequest setValue:@(artwork) forKey:@"artworkHeight"];
            }
        } @catch (id exception) {}

        dispatch_semaphore_t done = dispatch_semaphore_create(0);
        request(queueRequest, nil, nil, dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^(id playbackQueue, NSError *error) {
            @autoreleasepool {
                if (error || !playbackQueue) {
                    printJSON(@{@"error": error.localizedDescription ?: @"empty"});
                } else {
                    NSMutableArray *items = [NSMutableArray array];
                    for (id item in value(playbackQueue, @"contentItems") ?: @[]) {
                        id metadata = value(item, @"metadata");
                        NSMutableDictionary *entry = [NSMutableDictionary dictionary];
                        entry[@"id"] = string(item, @"identifier") ?: @"";
                        entry[@"title"] = string(metadata, @"title") ?: @"";
                        entry[@"artist"] = string(metadata, @"trackArtistName") ?: string(metadata, @"albumArtistName") ?: @"";
                        entry[@"album"] = string(metadata, @"albumName") ?: @"";
                        id duration = value(metadata, @"duration");
                        if ([duration isKindOfClass:NSNumber.class]) entry[@"duration"] = duration;
                        id image = value(value(item, @"artwork"), @"imageData");
                        if ([image isKindOfClass:NSData.class] && [image length] > 0) {
                            entry[@"artwork"] = [image base64EncodedStringWithOptions:0];
                        }
                        [items addObject:entry];
                    }
                    id location = value(playbackQueue, @"location");
                    printJSON(@{@"location": [location isKindOfClass:NSNumber.class] ? location : @0, @"items": items});
                }
            }
            dispatch_semaphore_signal(done);
        });
        if (dispatch_semaphore_wait(done, dispatch_time(DISPATCH_TIME_NOW, 5 * NSEC_PER_SEC)) != 0) {
            printJSON(@{@"error": @"timeout"});
        }
    }
}

/// NI_QUEUE_ITEM: the identifier of the item to play, from queue_get_env.
/// NI_QUEUE_OFFSET: how far after the playing item it is (1 for the next).
/// Apple Music ignores the command without the offset, though it answers ok.
/// Prints {"ok": true|false}.
__attribute__((visibility("default")))
void queue_play_env(void *perl, void *cv) {
    @autoreleasepool {
        SendCommandFunction send = (SendCommandFunction)dlsym(mediaRemote(), "MRMediaRemoteSendCommand");
        CFStringRef *itemKey = (CFStringRef *)dlsym(mediaRemote(), "kMRMediaRemoteOptionContentItemID");
        CFStringRef *offsetKey = (CFStringRef *)dlsym(mediaRemote(), "kMRMediaRemoteOptionPlaybackQueueOffset");
        const char *item = getenv("NI_QUEUE_ITEM");
        const char *offsetText = getenv("NI_QUEUE_OFFSET");
        if (!send || !itemKey || !item || !*item) { printJSON(@{@"ok": @NO}); return; }
        NSMutableDictionary *options = [NSMutableDictionary dictionaryWithObject:@(item) forKey:(__bridge NSString *)*itemKey];
        if (offsetKey && offsetText) options[(__bridge NSString *)*offsetKey] = @(atol(offsetText));
        Boolean sent = send(kPlayItemInPlaybackQueue, (__bridge CFDictionaryRef)options);
        // The command leaves asynchronously: a process that exits at once
        // drops it (the player never switched, though this said ok).
        [[NSRunLoop currentRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:1.0]];
        printJSON(@{@"ok": @(sent)});
    }
}
