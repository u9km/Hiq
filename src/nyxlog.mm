#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>

extern "C" {
#include "nyxlog.h"
}

#include <os/log.h>
#include <pthread.h>
#include <stdarg.h>
#include <stdio.h>
#include <string.h>
#include <sys/sysctl.h>
#include <sys/time.h>
#include <time.h>

// ══════════════════════════════════════════════════════════════════
// State (MRC-Safe + Thread-Safe)
// ══════════════════════════════════════════════════════════════════
static UIWindow*                  g_logWin         = nil;
static UIView*                    g_logPanel       = nil;
static UILabel*                   g_logLabel       = nil;
static NSMutableArray<NSString*>* g_logLines       = nil;
static NSString*                  g_webhookURL     = nil;
static char                       g_logFilePath[512] = {0};
static char                       g_deviceModel[64]  = "iOS";
static pthread_mutex_t            g_lock           = PTHREAD_MUTEX_INITIALIZER;
static BOOL                       g_overlayVisible = YES;
static BOOL                       g_uiDirty        = NO;
static const NSUInteger           MAX_LINES_ON_SCREEN = 18;
static const NSUInteger           MAX_LINES_STORED    = 200;

static void detect_device_model(void) {
    size_t sz = sizeof(g_deviceModel);
    if (sysctlbyname("hw.machine", g_deviceModel, &sz, NULL, 0) != 0 || g_deviceModel[0] == '\0') {
        strncpy(g_deviceModel, "iOS-arm64", sizeof(g_deviceModel) - 1);
        g_deviceModel[sizeof(g_deviceModel) - 1] = '\0';
    }
}

// ══════════════════════════════════════════════════════════════════
// Overlay UI (ALWAYS called on Main Thread — NEVER dispatch_sync)
// ══════════════════════════════════════════════════════════════════
static void ensure_overlay_on_main(void) {
    if (g_logPanel) return;

    UIWindowScene* activeScene = nil;
    if (@available(iOS 13.0, *)) {
        for (UIScene* scene in [UIApplication sharedApplication].connectedScenes) {
            if ([scene isKindOfClass:[UIWindowScene class]] &&
                (scene.activationState == UISceneActivationStateForegroundActive ||
                 scene.activationState == UISceneActivationStateForegroundInactive)) {
                activeScene = (UIWindowScene*)scene;
                break;
            }
        }
    }

    UIWindow* win = nil;
    if (activeScene) {
        win = [[UIWindow alloc] initWithWindowScene:activeScene];
        win.frame = activeScene.coordinateSpace.bounds;
    } else {
        win = [[UIWindow alloc] initWithFrame:[UIScreen mainScreen].bounds];
    }

    win.windowLevel = UIWindowLevelAlert + 100.0;
    win.backgroundColor = [UIColor clearColor];
    win.userInteractionEnabled = NO;

    UIViewController* vc = [[UIViewController alloc] init];
    vc.view.backgroundColor = [UIColor clearColor];
    vc.view.userInteractionEnabled = NO;
    win.rootViewController = vc;
    [vc release];

    CGRect bounds = win.bounds;
    CGFloat w = MIN(bounds.size.width - 24.0, 420.0);
    CGFloat h = MIN(bounds.size.height * 0.45, 240.0);
    CGFloat x = 12.0;
    CGFloat y = 44.0;

    UIView* panel = [[UIView alloc] initWithFrame:CGRectMake(x, y, w, h)];
    panel.backgroundColor = [UIColor colorWithRed:0.04 green:0.05 blue:0.08 alpha:0.72];
    panel.layer.cornerRadius = 10.0;
    panel.layer.borderColor = [UIColor colorWithRed:0.0 green:0.9 blue:0.45 alpha:0.35].CGColor;
    panel.layer.borderWidth = 1.0;
    panel.userInteractionEnabled = NO;
    panel.hidden = !g_overlayVisible;

    UILabel* label = [[UILabel alloc] initWithFrame:CGRectMake(8.0, 6.0, w - 16.0, h - 12.0)];
    label.textColor = [UIColor colorWithRed:0.15 green:1.0 blue:0.45 alpha:1.0];
    UIFont* mono = [UIFont fontWithName:@"Menlo" size:9.5];
    label.font = mono ? mono : [UIFont systemFontOfSize:9.5];
    label.numberOfLines = 0;
    label.lineBreakMode = NSLineBreakByTruncatingHead;
    label.text = @"";
    [panel addSubview:label];

    [win.rootViewController.view addSubview:panel];
    win.hidden = NO; // Show without stealing keyWindow from the game

    g_logWin   = win;   // owns +1
    g_logPanel = panel; // owns +1
    g_logLabel = label; // owns +1
}

static void schedule_overlay_refresh(void) {
    if (!g_overlayVisible) return;

    pthread_mutex_lock(&g_lock);
    if (g_uiDirty) {
        pthread_mutex_unlock(&g_lock);
        return; // Coalesce rapid bursts into a single main-thread update
    }
    g_uiDirty = YES;
    pthread_mutex_unlock(&g_lock);

    dispatch_async(dispatch_get_main_queue(), ^{
        @autoreleasepool {
            ensure_overlay_on_main();

            // Build immutable snapshot safely under mutex
            NSString* snapshot = nil;
            pthread_mutex_lock(&g_lock);
            g_uiDirty = NO;
            if (g_logLines && g_logLines.count > 0) {
                NSMutableString* s = [NSMutableString string];
                NSUInteger count = g_logLines.count;
                NSUInteger start = (count > MAX_LINES_ON_SCREEN) ? (count - MAX_LINES_ON_SCREEN) : 0;
                for (NSUInteger i = start; i < count; i++) {
                    [s appendString:g_logLines[i]];
                    if (i + 1 < count) [s appendString:@"\n"];
                }
                snapshot = [[s copy] autorelease];
            }
            pthread_mutex_unlock(&g_lock);

            if (g_logPanel) g_logPanel.hidden = !g_overlayVisible;
            if (g_logLabel && snapshot) {
                g_logLabel.text = snapshot;
            }
        }
    });
}

// ══════════════════════════════════════════════════════════════════
// Fast C File Appender (Called under g_lock — zero ObjC exceptions)
// ══════════════════════════════════════════════════════════════════
static void append_to_file_locked(const char* line) {
    if (g_logFilePath[0] == '\0' || !line) return;
    FILE* fp = fopen(g_logFilePath, "a");
    if (!fp) return;
    fputs(line, fp);
    fputc('\n', fp);
    fclose(fp);
}

// ══════════════════════════════════════════════════════════════════
// Webhook Sender (Async, MRC-Safe, Background Thread)
// ══════════════════════════════════════════════════════════════════
static void send_webhook(NSString* urlCopy, NSString* lineCopy) {
    if (!urlCopy || !lineCopy) return;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        @autoreleasepool {
            NSURL* u = [NSURL URLWithString:urlCopy];
            if (!u) return;

            NSMutableURLRequest* req = [NSMutableURLRequest requestWithURL:u];
            req.HTTPMethod = @"POST";
            [req setValue:@"application/json" forHTTPHeaderField:@"Content-Type"];
            req.timeoutInterval = 8.0;

            NSDictionary* body = @{
                @"device": [NSString stringWithUTF8String:g_deviceModel] ?: @"iOS",
                @"msg":    lineCopy,
                @"ts":     @([[NSDate date] timeIntervalSince1970])
            };

            NSError* jerr = nil;
            NSData* json = [NSJSONSerialization dataWithJSONObject:body options:0 error:&jerr];
            if (!json) return;

            req.HTTPBody = json;
            NSURLSessionDataTask* task = [[NSURLSession sharedSession]
                dataTaskWithRequest:req
                  completionHandler:^(NSData* d, NSURLResponse* r, NSError* e) {
                (void)d; (void)r; (void)e;
            }];
            [task resume];
        }
    });
}

// ══════════════════════════════════════════════════════════════════
// Public C ABI
// ══════════════════════════════════════════════════════════════════
extern "C" {

void NyxLogInit(void) {
    @autoreleasepool {
        detect_device_model();

        pthread_mutex_lock(&g_lock);
        if (!g_logLines) {
            g_logLines = [[NSMutableArray alloc] init]; // +1 retained
        }

        NSString* docs = [NSSearchPathForDirectoriesInDomains(
            NSDocumentDirectory, NSUserDomainMask, YES) firstObject];
        if (docs) {
            NSString* fullPath = [docs stringByAppendingPathComponent:@"nyx.log"];
            const char* utf8 = fullPath.UTF8String;
            if (utf8) {
                strncpy(g_logFilePath, utf8, sizeof(g_logFilePath) - 1);
                g_logFilePath[sizeof(g_logFilePath) - 1] = '\0';
                // Clear file on each launch
                FILE* fp = fopen(g_logFilePath, "w");
                if (fp) fclose(fp);
            }
        }
        pthread_mutex_unlock(&g_lock);

        dispatch_async(dispatch_get_main_queue(), ^{
            ensure_overlay_on_main();
        });

        NyxLog("══════════════════════════");
        NyxLog("NyxLog initialized");
        if (g_logFilePath[0] != '\0') {
            NyxLog("log file: %s", g_logFilePath);
        }
        NyxLog("══════════════════════════");
    }
}

void NyxLogSetWebhook(const char* url) {
    @autoreleasepool {
        pthread_mutex_lock(&g_lock);
        if (g_webhookURL) {
            [g_webhookURL release];
            g_webhookURL = nil;
        }
        if (url && url[0] != '\0') {
            g_webhookURL = [[NSString alloc] initWithUTF8String:url]; // +1 retained
        }
        pthread_mutex_unlock(&g_lock);

        if (url && url[0] != '\0') {
            NyxLog("webhook set: %s", url);
        }
    }
}

void NyxLogSetOverlayVisible(int visible) {
    g_overlayVisible = visible ? YES : NO;
    dispatch_async(dispatch_get_main_queue(), ^{
        if (g_logPanel) g_logPanel.hidden = !g_overlayVisible;
    });
}

void NyxLog(const char* fmt, ...) {
    if (!fmt) return;

    @autoreleasepool {
        char msg[2048];
        va_list args;
        va_start(args, fmt);
        vsnprintf(msg, sizeof(msg), fmt, args);
        va_end(args);
        msg[sizeof(msg) - 1] = '\0';

        // 1. System log
        os_log(OS_LOG_DEFAULT, "[Nyx] %{public}s", msg);

        // 2. Fast thread-safe timestamp (zero ObjC allocations)
        struct timeval tv;
        gettimeofday(&tv, NULL);
        struct tm tm_now;
        localtime_r(&tv.tv_sec, &tm_now);

        char fullLine[2112];
        snprintf(fullLine, sizeof(fullLine), "[%02d:%02d:%02d.%03d] %s",
                 tm_now.tm_hour, tm_now.tm_min, tm_now.tm_sec,
                 (int)(tv.tv_usec / 1000), msg);

        NSString* lineObj = [NSString stringWithUTF8String:fullLine];
        if (!lineObj) lineObj = @"[encoding error]";

        // 3. Store in memory + append to file + snapshot webhook URL under mutex
        NSString* webhookCopy = nil;
        pthread_mutex_lock(&g_lock);

        if (!g_logLines) {
            g_logLines = [[NSMutableArray alloc] init];
        }
        [g_logLines addObject:lineObj];
        if (g_logLines.count > MAX_LINES_STORED) {
            [g_logLines removeObjectAtIndex:0];
        }

        append_to_file_locked(fullLine);

        if (g_webhookURL) {
            webhookCopy = [[g_webhookURL copy] autorelease];
        }
        pthread_mutex_unlock(&g_lock);

        // 4. Refresh UI + send webhook safely outside mutex
        schedule_overlay_refresh();
        if (webhookCopy) {
            send_webhook(webhookCopy, [[lineObj copy] autorelease]);
        }
    }
}

} // extern "C"
