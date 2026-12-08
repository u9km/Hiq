#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#include <os/log.h>
#include <stdarg.h>
#include <stdio.h>
#include <string.h>
#include <pthread.h>
#include "nyxlog.h"

// ══════════════════════════════════════════════════════════════════
// State
// ══════════════════════════════════════════════════════════════════
static UILabel*         g_logLabel = nil;
static UIView*          g_logPanel = nil;
static NSMutableArray<NSString*>* g_logLines = nil;
static NSString*        g_webhookURL = nil;
static NSString*        g_logFilePath = nil;
static pthread_mutex_t  g_lock = PTHREAD_MUTEX_INITIALIZER;
static BOOL             g_overlayVisible = YES;
static const NSUInteger MAX_LINES_ON_SCREEN = 20;

// ══════════════════════════════════════════════════════════════════
// Overlay UI (created on main thread)
// ══════════════════════════════════════════════════════════════════
static void ensure_overlay(void) {
    if (g_logPanel) return;
    dispatch_sync(dispatch_get_main_queue(), ^{
        if (g_logPanel) return;

        CGRect screen = [UIScreen mainScreen].bounds;
        CGFloat w = screen.size.width - 20;
        CGFloat h = 300;
        CGFloat y = 60;

        UIWindow* win = [[UIWindow alloc] initWithFrame:screen];
        win.windowLevel = UIWindowLevelAlert + 100;
        win.backgroundColor = [UIColor clearColor];
        win.userInteractionEnabled = NO;
        UIViewController* vc = [[UIViewController alloc] init];
        vc.view.backgroundColor = [UIColor clearColor];
        win.rootViewController = vc;
        [win makeKeyAndVisible];

        UIView* panel = [[UIView alloc] initWithFrame:CGRectMake(10, y, w, h)];
        panel.backgroundColor = [UIColor colorWithRed:0 green:0 blue:0 alpha:0.75];
        panel.layer.cornerRadius = 8;
        panel.userInteractionEnabled = NO;

        UILabel* label = [[UILabel alloc] initWithFrame:CGRectMake(6, 6, w - 12, h - 12)];
        label.textColor = [UIColor colorWithRed:0.0 green:1.0 blue:0.4 alpha:1.0];
        label.font = [UIFont fontWithName:@"Menlo" size:9];
        label.numberOfLines = 0;
        label.lineBreakMode = NSLineBreakByTruncatingTail;
        label.text = @"";
        [panel addSubview:label];

        [vc.view addSubview:panel];
        g_logPanel = panel;
        g_logLabel = label;
    });
}

static void update_overlay(NSString* line) {
    if (!g_overlayVisible) return;
    dispatch_async(dispatch_get_main_queue(), ^{
        if (!g_logLabel) ensure_overlay();
        if (!g_logLabel) return;
        NSMutableString* s = [NSMutableString string];
        NSUInteger count = g_logLines.count;
        NSUInteger start = count > MAX_LINES_ON_SCREEN ? count - MAX_LINES_ON_SCREEN : 0;
        for (NSUInteger i = start; i < count; i++) {
            [s appendString:g_logLines[i]];
            [s appendString:@"\n"];
        }
        g_logLabel.text = s;
    });
}

// ══════════════════════════════════════════════════════════════════
// File appender
// ══════════════════════════════════════════════════════════════════
static void append_to_file(NSString* line) {
    if (!g_logFilePath) return;
    NSFileHandle* fh = [NSFileHandle fileHandleForWritingAtPath:g_logFilePath];
    if (!fh) {
        [[NSFileManager defaultManager] createFileAtPath:g_logFilePath
                                                contents:nil
                                              attributes:nil];
        fh = [NSFileHandle fileHandleForWritingAtPath:g_logFilePath];
    }
    if (!fh) return;
    @try {
        [fh seekToEndOfFile];
        NSData* data = [[line stringByAppendingString:@"\n"] dataUsingEncoding:NSUTF8StringEncoding];
        [fh writeData:data];
        [fh closeFile];
    } @catch (NSException* e) {
        // silent fail — logging must never crash
    }
}

// ══════════════════════════════════════════════════════════════════
// Webhook sender (async, non-blocking)
// ══════════════════════════════════════════════════════════════════
static void send_webhook(NSString* line) {
    if (!g_webhookURL) return;
    NSString* url = g_webhookURL;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        @autoreleasepool {
            NSURL* u = [NSURL URLWithString:url];
            if (!u) return;
            NSMutableURLRequest* req = [NSMutableURLRequest requestWithURL:u];
            req.HTTPMethod = @"POST";
            [req setValue:@"application/json" forHTTPHeaderField:@"Content-Type"];
            NSDictionary* body = @{
                @"device": [[UIDevice currentDevice] name] ?: @"unknown",
                @"msg": line,
                @"ts": @([[NSDate date] timeIntervalSince1970])
            };
            NSError* jerr = nil;
            NSData* json = [NSJSONSerialization dataWithJSONObject:body
                                                           options:0
                                                             error:&jerr];
            if (!json) return;
            req.HTTPBody = json;
            req.timeoutInterval = 10;
            NSURLSession* sess = [NSURLSession sharedSession];
            NSURLSessionDataTask* task = [sess dataTaskWithRequest:req
                                                 completionHandler:^(NSData* d, NSURLResponse* r, NSError* e) {
                (void)d; (void)r; (void)e;
            }];
            [task resume];
        }
    });
}

// ══════════════════════════════════════════════════════════════════
// Public API
// ══════════════════════════════════════════════════════════════════
void NyxLogInit(void) {
    if (!g_logLines) {
        g_logLines = [NSMutableArray array];
    }

    // Log file in Documents
    NSString* docs = [NSSearchPathForDirectoriesInDomains(NSDocumentDirectory,
                                                          NSUserDomainMask,
                                                          YES) firstObject];
    if (docs) {
        g_logFilePath = [docs stringByAppendingPathComponent:@"nyx.log"];
        // clear on each launch
        [[NSFileManager defaultManager] removeItemAtPath:g_logFilePath error:nil];
        [[NSFileManager defaultManager] createFileAtPath:g_logFilePath
                                                contents:nil
                                              attributes:nil];
    }

    ensure_overlay();
    NyxLog("══════════════════════════");
    NyxLog("NyxLog initialized");
    NyxLog("log file: %@", g_logFilePath);
    NyxLog("══════════════════════════");
}

void NyxLogSetWebhook(const char* url) {
    if (url && strlen(url) > 0) {
        g_webhookURL = [NSString stringWithUTF8String:url];
        NyxLog("webhook set: %@", g_webhookURL);
    } else {
        g_webhookURL = nil;
    }
}

void NyxLogSetOverlayVisible(int visible) {
    g_overlayVisible = visible ? YES : NO;
    dispatch_async(dispatch_get_main_queue(), ^{
        if (g_logPanel) g_logPanel.hidden = !g_overlayVisible;
    });
}

void NyxLog(const char* fmt, ...) {
    char buf[2048];
    va_list args;
    va_start(args, fmt);
    vsnprintf(buf, sizeof(buf), fmt, args);
    va_end(args);

    // 1. os_log (in case any tool is listening)
    os_log(OS_LOG_DEFAULT, "[Nyx] %{public}s", buf);

    // 2. Build timestamped line
    NSDateFormatter* df = [[NSDateFormatter alloc] init];
    df.dateFormat = @"HH:mm:ss.SSS";
    NSString* ts = [df stringFromDate:[NSDate date]];
    NSString* line = [NSString stringWithFormat:@"[%@] %s", ts, buf];

    // 3. Store in memory + UI + file + webhook
    pthread_mutex_lock(&g_lock);

    if (!g_logLines) g_logLines = [NSMutableArray array];
    [g_logLines addObject:line];
    if (g_logLines.count > 200) {
        [g_logLines removeObjectAtIndex:0];
    }

    pthread_mutex_unlock(&g_lock);

    update_overlay(line);
    append_to_file(line);
    send_webhook(line);
}
