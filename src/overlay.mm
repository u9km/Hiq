// src/overlay.mm — Crash-safe, zero-race UIKit ESP overlay (Objective-C++ / MRC)
#import <UIKit/UIKit.h>
#import <QuartzCore/QuartzCore.h>

extern "C" {
#include "widgets.h"
}

#include <atomic>
#include <cmath>
#include <cstdint>
#include <cstring>
#include <os/log.h>
#include <unordered_map>

#ifndef M_PI
#define M_PI 3.14159265358979323846
#endif

// ══════════════════════════════════════════════════════════════════
// Orientation-aware root controller (non-interactive)
// ══════════════════════════════════════════════════════════════════
@interface NyxOverlayVC : UIViewController
@end

@implementation NyxOverlayVC
- (BOOL)prefersStatusBarHidden { return YES; }
- (BOOL)shouldAutorotate { return YES; }
- (UIInterfaceOrientationMask)supportedInterfaceOrientations {
    return UIInterfaceOrientationMaskAll;
}
@end

// ══════════════════════════════════════════════════════════════════
// State (Main-thread UI registry + Atomic ID generator)
// ══════════════════════════════════════════════════════════════════
static UIWindow*                              g_win     = nil;
static std::atomic<uintptr_t>                 g_next_id { 1 };
static std::unordered_map<uintptr_t, UIView*> g_views;

struct WidgetSnapshot {
    int    type;
    float  x, y, w, h;
    float  r, g, b, a;
    float  angle;
    int    visible;
    char   text[256];
};

static inline float clamp01(float v) {
    if (!std::isfinite(v)) return 0.0f;
    if (v < 0.0f) return 0.0f;
    if (v > 1.0f) return 1.0f;
    return v;
}

static inline WidgetSnapshot capture_snapshot(const Widget* w) {
    WidgetSnapshot s{};
    s.type    = (int)w->type;
    s.x       = w->x;
    s.y       = w->y;
    s.w       = w->w;
    s.h       = w->h;
    s.r       = w->r;
    s.g       = w->g;
    s.b       = w->b;
    s.a       = w->a;
    s.angle   = w->angle;
    s.visible = w->visible;
    if (w->text) {
        std::strncpy(s.text, w->text, sizeof(s.text) - 1);
        s.text[sizeof(s.text) - 1] = '\0';
    } else {
        s.text[0] = '\0';
    }
    return s;
}

static void ensure_overlay_window_on_main(void) {
    if (g_win) return;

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

    win.windowLevel = UIWindowLevelAlert + 10.0;
    win.backgroundColor = [UIColor clearColor];
    win.userInteractionEnabled = NO;

    NyxOverlayVC* vc = [[NyxOverlayVC alloc] init];
    vc.view.backgroundColor = [UIColor clearColor];
    vc.view.userInteractionEnabled = NO;
    win.rootViewController = vc;
    [vc release];

    win.hidden = NO; // Visible without stealing keyWindow from the game
    g_win = win;     // owns +1 ref

    os_log(OS_LOG_DEFAULT, "[ModeA] ESP overlay window created");
}

static void apply_snapshot_on_main(UIView* v, const WidgetSnapshot& s) {
    if (!v) return;

    // Guard against NaN/Inf from 3D->2D projection (prevents CALayerInvalidGeometry crash)
    bool geomOk = std::isfinite(s.x) && std::isfinite(s.y) &&
                  std::isfinite(s.w) && std::isfinite(s.h) &&
                  std::isfinite(s.angle);

    if (!geomOk || s.visible == 0 || s.w <= 0.0f || s.h <= 0.0f) {
        v.hidden = YES;
        return;
    }

    // Clamp extreme off-screen coordinates to keep CoreAnimation stable
    CGFloat x = (CGFloat)std::fmax(-8000.0f, std::fmin(8000.0f, s.x));
    CGFloat y = (CGFloat)std::fmax(-8000.0f, std::fmin(8000.0f, s.y));
    CGFloat w = (CGFloat)std::fmin(8000.0f, s.w);
    CGFloat h = (CGFloat)std::fmin(8000.0f, s.h);

    // Always use bounds + center + transform (setting .frame with non-identity transform corrupts layout)
    v.hidden    = NO;
    v.bounds    = CGRectMake(0.0, 0.0, w, h);
    v.center    = CGPointMake(x + w * 0.5, y + h * 0.5);
    v.transform = (std::fabs(s.angle) > 0.001f)
        ? CGAffineTransformMakeRotation((CGFloat)s.angle * (CGFloat)(M_PI / 180.0))
        : CGAffineTransformIdentity;

    UIColor* col = [UIColor colorWithRed:clamp01(s.r)
                                   green:clamp01(s.g)
                                    blue:clamp01(s.b)
                                   alpha:clamp01(s.a)];

    if (s.type == W_BORDER || s.type == W_CANVAS || s.type == W_IMAGE) {
        v.backgroundColor = col;
    } else if (s.type == W_TEXTTBLOCK) {
        UILabel* lb = (UILabel*)v;
        NSString* str = [NSString stringWithUTF8String:s.text];
        lb.text = str ? str : @"";
        lb.textColor = col;
        lb.backgroundColor = [UIColor clearColor];
    }
}

// ══════════════════════════════════════════════════════════════════
// Public C ABI
// ══════════════════════════════════════════════════════════════════
extern "C" {

void widgets_create_uiwindow(void) {
    if ([NSThread isMainThread]) {
        ensure_overlay_window_on_main();
    } else {
        dispatch_async(dispatch_get_main_queue(), ^{
            ensure_overlay_window_on_main();
        });
    }
}

void ui_create_view_for_widget(Widget* w) {
    if (!w || w->native) return;

    // Assign unique token synchronously on calling thread to prevent duplicate views
    uintptr_t wid = g_next_id.fetch_add(1, std::memory_order_relaxed);
    w->native = (void*)wid;

    WidgetSnapshot snap = capture_snapshot(w);

    dispatch_async(dispatch_get_main_queue(), ^{
        @autoreleasepool {
            ensure_overlay_window_on_main();
            if (g_views.find(wid) != g_views.end()) return;

            UIView* v = nil;
            switch (snap.type) {
                case W_BORDER:
                case W_CANVAS:
                    v = [[UIView alloc] init];
                    break;
                case W_TEXTTBLOCK: {
                    UILabel* lb = [[UILabel alloc] init];
                    lb.font = [UIFont boldSystemFontOfSize:11.0];
                    lb.backgroundColor = [UIColor clearColor];
                    lb.adjustsFontSizeToFitWidth = YES;
                    lb.minimumScaleFactor = 0.7;
                    lb.layer.shadowColor = [UIColor blackColor].CGColor;
                    lb.layer.shadowOpacity = 0.85;
                    lb.layer.shadowRadius = 1.5;
                    lb.layer.shadowOffset = CGSizeMake(0.5, 0.5);
                    v = lb;
                    break;
                }
                case W_IMAGE:
                    v = [[UIImageView alloc] init];
                    break;
                default:
                    return;
            }

            v.userInteractionEnabled = NO;
            if (g_win && g_win.rootViewController) {
                [g_win.rootViewController.view addSubview:v];
            }

            g_views[wid] = v; // owns +1 ref from alloc/init
            apply_snapshot_on_main(v, snap);
        }
    });
}

void ui_update_widget(Widget* w) {
    if (!w) return;
    if (!w->native) {
        ui_create_view_for_widget(w);
        return;
    }

    uintptr_t wid = (uintptr_t)w->native;
    WidgetSnapshot snap = capture_snapshot(w);

    dispatch_async(dispatch_get_main_queue(), ^{
        @autoreleasepool {
            auto it = g_views.find(wid);
            if (it == g_views.end() || !it->second) return;
            apply_snapshot_on_main(it->second, snap);
        }
    });
}

void ui_destroy_widget(Widget* w) {
    if (!w || !w->native) return;

    uintptr_t wid = (uintptr_t)w->native;
    w->native = NULL;

    dispatch_async(dispatch_get_main_queue(), ^{
        @autoreleasepool {
            auto it = g_views.find(wid);
            if (it == g_views.end()) return;
            UIView* v = it->second;
            g_views.erase(it);
            if (v) {
                [v removeFromSuperview];
                [v release];
            }
        }
    });
}

} // extern "C"
