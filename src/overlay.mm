#import <UIKit/UIKit.h>
#include "widgets.h"
#include <os/log.h>

// ══════════════════════════════════════════════════════════════════
// Forward declarations — required because functions call each other
// ══════════════════════════════════════════════════════════════════
void ui_create_view_for_widget(Widget* w);
void ui_update_widget(Widget* w);
void ui_destroy_widget(Widget* w);

static UIWindow* g_win = nil;

void widgets_create_uiwindow(void) {
    dispatch_async(dispatch_get_main_queue(), ^{
        if (g_win) return;
        g_win = [[UIWindow alloc] initWithFrame:[UIScreen mainScreen].bounds];
        g_win.windowLevel = UIWindowLevelAlert + 10;
        g_win.backgroundColor = [UIColor clearColor];
        g_win.userInteractionEnabled = NO;
        UIViewController* vc = [[UIViewController alloc] init];
        vc.view.backgroundColor = [UIColor clearColor];
        g_win.rootViewController = vc;
        [g_win makeKeyAndVisible];
        os_log(OS_LOG_DEFAULT, "[ModeA] window created");
    });
}

void ui_create_view_for_widget(Widget* w) {
    if (!w || w->native) return;
    dispatch_async(dispatch_get_main_queue(), ^{
        UIView* v = nil;
        switch (w->type) {
            case W_BORDER:     v = [[UIView alloc] init]; break;
            case W_CANVAS:     v = [[UIView alloc] init]; break;
            case W_TEXTTBLOCK: v = [[UILabel alloc] init]; break;
            case W_IMAGE:      v = [[UIImageView alloc] init]; break;
            default: return;
        }
        v.userInteractionEnabled = NO;
        if (g_win && g_win.rootViewController) {
            [g_win.rootViewController.view addSubview:v];
        }
        // Non-ARC: plain cast (no __bridge_retained needed)
        w->native = (void*)v;
        ui_update_widget(w);
    });
}

void ui_update_widget(Widget* w) {
    if (!w) return;
    if (!w->native) { ui_create_view_for_widget(w); return; }
    dispatch_async(dispatch_get_main_queue(), ^{
        UIView* v = (UIView*)w->native;
        if (!v) return;
        v.frame = CGRectMake(w->x, w->y, w->w, w->h);
        v.hidden = (w->visible == 0);
        if (w->angle != 0) {
            v.transform = CGAffineTransformMakeRotation(w->angle * M_PI / 180.0);
        }
        if (w->type == W_BORDER || w->type == W_CANVAS || w->type == W_IMAGE) {
            v.backgroundColor = [UIColor colorWithRed:w->r
                                                green:w->g
                                                 blue:w->b
                                                alpha:w->a];
        } else if (w->type == W_TEXTTBLOCK) {
            UILabel* lb = (UILabel*)v;
            lb.text = [NSString stringWithUTF8String:w->text];
            lb.textColor = [UIColor colorWithRed:w->r
                                           green:w->g
                                            blue:w->b
                                           alpha:w->a];
            lb.font = [UIFont systemFontOfSize:12];
        }
    });
}

void ui_destroy_widget(Widget* w) {
    if (!w || !w->native) return;
    void* native = w->native;
    w->native = NULL;
    dispatch_async(dispatch_get_main_queue(), ^{
        UIView* v = (UIView*)native;
        if (!v) return;
        [v removeFromSuperview];
        [v release];   // non-ARC: we own it from alloc/init
    });
}
