// A tiny bridge to the private MediaRemote framework, so the notch can show and control
// whatever is playing in any app: Music, Spotify, Safari, Chrome, Podcasts, VLC, IINA and more.
//
// Since macOS 15.4, mediaremoted only answers entitled clients. /usr/bin/perl is one of them,
// so the app runs this library inside a perl process and reads its output.

#import <Foundation/Foundation.h>
#include <dlfcn.h>
#include <stdio.h>
#include <stdlib.h>
#include "MediaRemoteBridge.h"

typedef void (*MRRegisterFn)(dispatch_queue_t queue);
typedef void (*MRGetInfoFn)(dispatch_queue_t queue, void (^handler)(CFDictionaryRef info));
typedef void (*MRGetIsPlayingFn)(dispatch_queue_t queue, void (^handler)(Boolean playing));
typedef void (*MRGetClientFn)(dispatch_queue_t queue, void (^handler)(id client));
typedef CFStringRef (*MRClientStringFn)(id client);
typedef Boolean (*MRSendCommandFn)(int command, CFDictionaryRef options);
typedef void (*MRSetElapsedFn)(double seconds);

static void *framework = NULL;
static NSString *lastArtworkKey = nil;

static BOOL loadFramework(void) {
    if (framework) return YES;
    framework = dlopen("/System/Library/PrivateFrameworks/MediaRemote.framework/MediaRemote", RTLD_NOW);
    return framework != NULL;
}

static void writeLine(NSDictionary *payload) {
    NSData *data = [NSJSONSerialization dataWithJSONObject:payload options:0 error:nil];
    if (!data) return;
    fwrite(data.bytes, 1, data.length, stdout);
    fputc('\n', stdout);
    fflush(stdout);
}

static NSString *stringValue(id value) {
    return [value isKindOfClass:[NSString class]] ? value : nil;
}

static NSNumber *numberValue(id value) {
    return [value isKindOfClass:[NSNumber class]] ? value : nil;
}

static void emitNowPlaying(void) {
    MRGetInfoFn getInfo = (MRGetInfoFn)dlsym(framework, "MRMediaRemoteGetNowPlayingInfo");
    MRGetIsPlayingFn getIsPlaying = (MRGetIsPlayingFn)dlsym(framework, "MRMediaRemoteGetNowPlayingApplicationIsPlaying");
    MRGetClientFn getClient = (MRGetClientFn)dlsym(framework, "MRMediaRemoteGetNowPlayingClient");
    MRClientStringFn clientBundle = (MRClientStringFn)dlsym(framework, "MRNowPlayingClientGetBundleIdentifier");
    MRClientStringFn parentBundle = (MRClientStringFn)dlsym(framework, "MRNowPlayingClientGetParentAppBundleIdentifier");
    if (!getInfo || !getIsPlaying) return;

    dispatch_queue_t queue = dispatch_get_main_queue();
    getInfo(queue, ^(CFDictionaryRef cfInfo) {
        NSDictionary *info = (__bridge NSDictionary *)cfInfo;
        void (^finish)(NSString *, NSString *) = ^(NSString *bundle, NSString *parent) {
            getIsPlaying(queue, ^(Boolean playing) {
                NSString *title = stringValue(info[@"kMRMediaRemoteNowPlayingInfoTitle"]);
                if (!info || title.length == 0) {
                    writeLine(@{ @"empty": @YES });
                    lastArtworkKey = nil;
                    return;
                }
                NSMutableDictionary *out = [NSMutableDictionary dictionary];
                out[@"title"] = title;
                out[@"artist"] = stringValue(info[@"kMRMediaRemoteNowPlayingInfoArtist"]) ?: @"";
                out[@"album"] = stringValue(info[@"kMRMediaRemoteNowPlayingInfoAlbum"]) ?: @"";
                out[@"duration"] = numberValue(info[@"kMRMediaRemoteNowPlayingInfoDuration"]) ?: @0;
                out[@"playing"] = @(playing);
                if (bundle) out[@"bundle"] = bundle;
                if (parent) out[@"parent"] = parent;

                // Bring the elapsed time up to now: MediaRemote reports it as of a timestamp.
                double elapsed = numberValue(info[@"kMRMediaRemoteNowPlayingInfoElapsedTime"]).doubleValue;
                double rate = numberValue(info[@"kMRMediaRemoteNowPlayingInfoPlaybackRate"]).doubleValue;
                id stamp = info[@"kMRMediaRemoteNowPlayingInfoTimestamp"];
                if ([stamp isKindOfClass:[NSDate class]] && rate > 0) {
                    elapsed += [[NSDate date] timeIntervalSinceDate:stamp] * rate;
                }
                out[@"elapsed"] = @(MAX(0, elapsed));

                // Send artwork only when the track changes, to keep the stream small.
                NSString *key = [NSString stringWithFormat:@"%@|%@|%@", bundle ?: @"", title, out[@"album"]];
                id artwork = info[@"kMRMediaRemoteNowPlayingInfoArtworkData"];
                if ([artwork isKindOfClass:[NSData class]] && ![key isEqualToString:lastArtworkKey]) {
                    out[@"artwork"] = [(NSData *)artwork base64EncodedStringWithOptions:0];
                    lastArtworkKey = key;
                }
                writeLine(out);
            });
        };

        if (getClient && clientBundle) {
            getClient(queue, ^(id client) {
                NSString *bundle = client ? (__bridge NSString *)clientBundle(client) : nil;
                NSString *parent = (client && parentBundle) ? (__bridge NSString *)parentBundle(client) : nil;
                finish(bundle, parent);
            });
        } else {
            finish(nil, nil);
        }
    });
}

void notchbridge_stream(void *interpreter, void *cv) {
    (void)interpreter;
    (void)cv;
    @autoreleasepool {
        if (!loadFramework()) {
            writeLine(@{ @"error": @"MediaRemote could not be loaded" });
            exit(2);
        }
        MRRegisterFn registerForNotifications = (MRRegisterFn)dlsym(framework, "MRMediaRemoteRegisterForNowPlayingNotifications");
        if (registerForNotifications) registerForNotifications(dispatch_get_main_queue());

        NSArray *names = @[
            @"kMRMediaRemoteNowPlayingInfoDidChangeNotification",
            @"kMRMediaRemoteNowPlayingApplicationIsPlayingDidChangeNotification",
            @"kMRMediaRemoteNowPlayingApplicationDidChangeNotification"
        ];
        for (NSString *name in names) {
            [[NSNotificationCenter defaultCenter] addObserverForName:name object:nil queue:[NSOperationQueue mainQueue] usingBlock:^(NSNotification *note) {
                (void)note;
                emitNowPlaying();
            }];
        }

        // A slow heartbeat corrects drift and notices players that don't post changes.
        [NSTimer scheduledTimerWithTimeInterval:5.0 repeats:YES block:^(NSTimer *timer) {
            (void)timer;
            emitNowPlaying();
        }];

        writeLine(@{ @"ready": @YES });
        emitNowPlaying();
        [[NSRunLoop mainRunLoop] run];
    }
}

void notchbridge_command(void *interpreter, void *cv) {
    (void)interpreter;
    (void)cv;
    @autoreleasepool {
        if (!loadFramework()) exit(2);
        const char *raw = getenv("NOTCHBRIDGE_COMMAND");
        NSString *command = raw ? [NSString stringWithUTF8String:raw] : @"toggle";

        if ([command isEqualToString:@"seek"]) {
            MRSetElapsedFn setElapsed = (MRSetElapsedFn)dlsym(framework, "MRMediaRemoteSetElapsedTime");
            const char *seconds = getenv("NOTCHBRIDGE_SEEK");
            if (setElapsed && seconds) setElapsed(atof(seconds));
        } else {
            MRSendCommandFn send = (MRSendCommandFn)dlsym(framework, "MRMediaRemoteSendCommand");
            // MRMediaRemoteCommand values: play 0, pause 1, toggle 2, next 4, previous 5,
            // toggle shuffle 6, toggle repeat 7.
            int code = 2;
            if ([command isEqualToString:@"play"]) code = 0;
            else if ([command isEqualToString:@"shuffle"]) code = 6;
            else if ([command isEqualToString:@"repeat"]) code = 7;
            else if ([command isEqualToString:@"pause"]) code = 1;
            else if ([command isEqualToString:@"next"]) code = 4;
            else if ([command isEqualToString:@"previous"]) code = 5;
            if (send) send(code, NULL);
        }
        // Give the command a moment to be delivered before the process exits.
        CFRunLoopRunInMode(kCFRunLoopDefaultMode, 0.25, false);
    }
}
