// src/menu.mm — Native UIKit Floating Menu synced to script.lua (60Hz / Objective-C++ MRC)
#import <UIKit/UIKit.h>

extern "C" {
#include "lua.h"
#include "lauxlib.h"
#include "menu.h"
#include "nyxlog.h"
void sdk_set_screen_size(float width, float height);
}

#include <atomic>
#include <cstring>

static dispatch_queue_t nyx_lua_queue(void) {
    static dispatch_queue_t q = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        q = dispatch_queue_create("nyx.lua.exec", DISPATCH_QUEUE_SERIAL);
    });
    return q;
}

static lua_State*        g_L        = NULL;
static dispatch_source_t g_espTimer = nil;
static std::atomic<bool> g_esp_busy { false };
static uint32_t          g_tick_div = 0;

// ══════════════════════════════════════════════════════════════════
// Lua Helpers (always invoked on nyx_lua_queue)
// ══════════════════════════════════════════════════════════════════
static int split_path(char* buf, char** tokens, int maxTokens) {
    int count = 0;
    char* p = buf;
    while (*p && count < maxTokens) {
        tokens[count++] = p;
        char* dot = strchr(p, '.');
        if (!dot) break;
        *dot = '\0';
        p = dot + 1;
    }
    return count;
}

static bool push_container_table(lua_State* L, char** tokens, int count) {
    if (count < 2) return false;
    lua_getglobal(L, tokens[0]);
    if (!lua_istable(L, -1)) {
        lua_pop(L, 1);
        lua_newtable(L);
        lua_pushvalue(L, -1);
        lua_setglobal(L, tokens[0]);
    }
    for (int i = 1; i < count - 1; i++) {
        lua_getfield(L, -1, tokens[i]);
        if (!lua_istable(L, -1)) {
            lua_pop(L, 1);
            lua_newtable(L);
            lua_pushvalue(L, -1);
            lua_setfield(L, -3, tokens[i]);
        }
        lua_remove(L, -2);
    }
    return true;
}

static void lua_set_bool(lua_State* L, const char* path, bool val) {
    if (!L || !path || !path[0]) return;
    int top = lua_gettop(L);
    char buf[256];
    strncpy(buf, path, sizeof(buf) - 1);
    buf[sizeof(buf) - 1] = '\0';

    char* tokens[16];
    int n = split_path(buf, tokens, 16);
    if (n == 1) {
        lua_pushboolean(L, val ? 1 : 0);
        lua_setglobal(L, tokens[0]);
    } else if (n >= 2 && push_container_table(L, tokens, n)) {
        lua_pushboolean(L, val ? 1 : 0);
        lua_setfield(L, -2, tokens[n - 1]);
    }
    lua_settop(L, top);
}

static void lua_set_number(lua_State* L, const char* path, double val) {
    if (!L || !path || !path[0]) return;
    int top = lua_gettop(L);
    char buf[256];
    strncpy(buf, path, sizeof(buf) - 1);
    buf[sizeof(buf) - 1] = '\0';

    char* tokens[16];
    int n = split_path(buf, tokens, 16);
    if (n == 1) {
        lua_pushnumber(L, (lua_Number)val);
        lua_setglobal(L, tokens[0]);
    } else if (n >= 2 && push_container_table(L, tokens, n)) {
        lua_pushnumber(L, (lua_Number)val);
        lua_setfield(L, -2, tokens[n - 1]);
    }
    lua_settop(L, top);
}

static void lua_call_path(lua_State* L, const char* path, bool verbose) {
    if (!L || !path || !path[0]) return;
    int top = lua_gettop(L);

    char buf[256];
    strncpy(buf, path, sizeof(buf) - 1);
    buf[sizeof(buf) - 1] = '\0';

    char* tokens[16];
    int n = split_path(buf, tokens, 16);
    if (n == 1) {
        lua_getglobal(L, tokens[0]);
    } else if (n >= 2 && push_container_table(L, tokens, n)) {
        lua_getfield(L, -1, tokens[n - 1]);
        lua_remove(L, -2);
    } else {
        lua_settop(L, top);
        return;
    }

    if (lua_isfunction(L, -1)) {
        if (lua_pcall(L, 0, 0, 0) != LUA_OK) {
            const char* err = lua_tostring(L, -1);
            NyxLog("[LuaErr] %s: %s", path, err ? err : "?");
        } else if (verbose) {
            NyxLog("[Menu] %s OK", path);
        }
    } else if (verbose) {
        NyxLog("[Menu] %s missing", path);
    }
    lua_settop(L, top);
}

static void esp_tick(void) {
    if (g_L) {
        g_tick_div++;

        // 60Hz smooth ESP position & line tracking
        lua_call_path(g_L, "PlayerMapMarker.UpdateESPLight", false);

        // Full entity scan every ~0.32s (20 frames at 60Hz)
        if ((g_tick_div % 20) == 0) {
            lua_call_path(g_L, "PlayerMapMarker.ScanAndUpdate", false);
        }

        // Aimbot V2 update at 60Hz
        lua_call_path(g_L, "AimTouch", false);
    }
    g_esp_busy.store(false, std::memory_order_release);
}

// ══════════════════════════════════════════════════════════════════
// Pass-Through Overlay Window
// ══════════════════════════════════════════════════════════════════
@interface NyxMenuWindow : UIWindow
@end

@implementation NyxMenuWindow
- (UIView*)hitTest:(CGPoint)point withEvent:(UIEvent*)event {
    UIView* hit = [super hitTest:point withEvent:event];
    if (!hit || hit == self || hit == self.rootViewController.view) {
        return nil;
    }
    return hit;
}
@end

// ══════════════════════════════════════════════════════════════════
// Floating Menu Controller
// ══════════════════════════════════════════════════════════════════
@interface NyxMenuVC : UIViewController {
    UIButton*     _floatBtn;
    UIView*       _panel;
    UIScrollView* _scroll;
    BOOL          _expanded;
}
@end

@implementation NyxMenuVC

- (BOOL)prefersStatusBarHidden { return YES; }
- (BOOL)shouldAutorotate { return YES; }
- (UIInterfaceOrientationMask)supportedInterfaceOrientations {
    return UIInterfaceOrientationMaskAll;
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    CGSize sz = self.view.bounds.size;
    if (sz.width > 50.0 && sz.height > 50.0) {
        sdk_set_screen_size((float)sz.width, (float)sz.height);
    }
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = [UIColor clearColor];

    CGRect bounds = self.view.bounds;
    sdk_set_screen_size((float)bounds.size.width, (float)bounds.size.height);

    _floatBtn = [[UIButton buttonWithType:UIButtonTypeCustom] retain];
    _floatBtn.frame = CGRectMake(bounds.size.width - 54.0, 90.0, 42.0, 42.0);
    _floatBtn.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin | UIViewAutoresizingFlexibleBottomMargin;
    _floatBtn.backgroundColor = [UIColor colorWithRed:0.12 green:0.55 blue:0.95 alpha:0.92];
    _floatBtn.layer.cornerRadius = 21.0;
    _floatBtn.layer.borderWidth = 1.5;
    _floatBtn.layer.borderColor = [UIColor whiteColor].CGColor;
    [_floatBtn setTitle:@"N" forState:UIControlStateNormal];
    _floatBtn.titleLabel.font = [UIFont boldSystemFontOfSize:17.0];
    [_floatBtn addTarget:self action:@selector(togglePanel) forControlEvents:UIControlEventTouchUpInside];

    UIPanGestureRecognizer* pan = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(handlePan:)];
    [_floatBtn addGestureRecognizer:pan];
    [pan release];
    [self.view addSubview:_floatBtn];

    CGFloat pw = 290.0;
    CGFloat ph = MIN(340.0, bounds.size.height - 40.0);
    _panel = [[UIView alloc] initWithFrame:CGRectMake((bounds.size.width - pw) * 0.5,
                                                      (bounds.size.height - ph) * 0.5,
                                                      pw, ph)];
    _panel.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin | UIViewAutoresizingFlexibleRightMargin |
                              UIViewAutoresizingFlexibleTopMargin  | UIViewAutoresizingFlexibleBottomMargin;
    _panel.backgroundColor = [UIColor colorWithRed:0.07 green:0.08 blue:0.11 alpha:0.94];
    _panel.layer.cornerRadius = 14.0;
    _panel.layer.borderWidth = 1.0;
    _panel.layer.borderColor = [UIColor colorWithRed:0.20 green:0.60 blue:1.0 alpha:0.65].CGColor;
    _panel.hidden = YES;
    [self.view addSubview:_panel];

    UILabel* title = [[UILabel alloc] initWithFrame:CGRectMake(14.0, 10.0, pw - 54.0, 24.0)];
    title.text = @"NYX — ESP & AIMBOT V2 (60Hz)";
    title.textColor = [UIColor colorWithRed:0.35 green:0.75 blue:1.0 alpha:1.0];
    title.font = [UIFont boldSystemFontOfSize:13.0];
    [_panel addSubview:title];
    [title release];

    UIButton* closeBtn = [UIButton buttonWithType:UIButtonTypeCustom];
    closeBtn.frame = CGRectMake(pw - 36.0, 8.0, 26.0, 26.0);
    [closeBtn setTitle:@"✕" forState:UIControlStateNormal];
    [closeBtn setTitleColor:[UIColor lightGrayColor] forState:UIControlStateNormal];
    closeBtn.titleLabel.font = [UIFont boldSystemFontOfSize:14.0];
    [closeBtn addTarget:self action:@selector(togglePanel) forControlEvents:UIControlEventTouchUpInside];
    [_panel addSubview:closeBtn];

    _scroll = [[UIScrollView alloc] initWithFrame:CGRectMake(10.0, 40.0, pw - 20.0, ph - 48.0)];
    _scroll.showsVerticalScrollIndicator = YES;
    [_panel addSubview:_scroll];

    [self buildControls];
}

- (void)dealloc {
    [_floatBtn release];
    [_panel release];
    [_scroll release];
    [super dealloc];
}

- (void)buildControls {
    CGFloat w = _scroll.bounds.size.width;
    CGFloat y = 4.0;

    y = [self addSectionHeader:@"ESP (PlayerMapMarker)" atY:y width:w];
    y = [self addToggle:@"ESP Master (Start/Stop)" luaPath:@"PlayerMapMarker.bActive" defaultOn:YES atY:y width:w];
    y = [self addToggle:@"Snap Lines"              luaPath:@"PlayerMapMarker.bUseSnapLines" defaultOn:YES atY:y width:w];
    y = [self addToggle:@"Skeleton"                luaPath:@"PlayerMapMarker.bUseSkeleton" defaultOn:YES atY:y width:w];
    y = [self addToggle:@"2D Box"                  luaPath:@"PlayerMapMarker.bUseESPBox" defaultOn:NO atY:y width:w];
    y = [self addToggle:@"Health Bar"              luaPath:@"PlayerMapMarker.bUseHPBar" defaultOn:YES atY:y width:w];
    y = [self addToggle:@"Player Name"             luaPath:@"PlayerMapMarker.bShowName" defaultOn:YES atY:y width:w];
    y = [self addToggle:@"Distance"                luaPath:@"PlayerMapMarker.bShowDistance" defaultOn:YES atY:y width:w];
    y = [self addToggle:@"Enemy Counter"           luaPath:@"PlayerMapMarker.bShowCount" defaultOn:YES atY:y width:w];
    y = [self addToggle:@"Head Arrow"              luaPath:@"PlayerMapMarker.bUseArrowMarker" defaultOn:YES atY:y width:w];
    y = [self addToggle:@"FOV Circle"              luaPath:@"PlayerMapMarker.bShowFOVCircle" defaultOn:NO atY:y width:w];
    y = [self addToggle:@"Ground Circle"           luaPath:@"PlayerMapMarker.bShowGroundCircle" defaultOn:NO atY:y width:w];

    y = [self addSectionHeader:@"AIMBOT V2 (XthrlenConfig)" atY:y + 6.0 width:w];
    y = [self addToggle:@"Aimbot Enable"           luaPath:@"XthrlenConfig.AimTouchEnable" defaultOn:YES atY:y width:w];
    y = [self addToggle:@"Hipfire Aim"             luaPath:@"XthrlenConfig.AimTouchHipfire" defaultOn:YES atY:y width:w];
    y = [self addToggle:@"Scope Aim"               luaPath:@"XthrlenConfig.AimTouchScopeAll" defaultOn:YES atY:y width:w];
    y = [self addToggle:@"Ignore Knocked"          luaPath:@"XthrlenConfig.AimTouchHipIgKnock" defaultOn:YES atY:y width:w];
    y = [self addToggle:@"Ignore Bots"             luaPath:@"XthrlenConfig.AimTouchHipIgBot" defaultOn:NO atY:y width:w];
    y = [self addToggle:@"Shotgun Aim"             luaPath:@"XthrlenConfig.AimTouchSG" defaultOn:NO atY:y width:w];
    y = [self addToggle:@"Sniper Scope Aim"        luaPath:@"XthrlenConfig.AimTouchScopeSniper" defaultOn:NO atY:y width:w];
    y = [self addSlider:@"Hipfire FOV"   luaPath:@"XthrlenState.CustomTextData.AimTouchHipFOV"   min:5.0  max:100.0 val:30.0  atY:y width:w];
    y = [self addSlider:@"Scope FOV"     luaPath:@"XthrlenState.CustomTextData.AimTouchScopeFOV" min:5.0  max:100.0 val:30.0  atY:y width:w];
    y = [self addSlider:@"Aim Speed"     luaPath:@"XthrlenState.CustomTextData.AimTouchHipSpeed" min:10.0 max:100.0 val:100.0 atY:y width:w];

    y = [self addSectionHeader:@"BYPASS & ACTIONS" atY:y + 6.0 width:w];
    y = [self addToggle:@"Fake HWID"               luaPath:@"LexusConfig.FakeHWID" defaultOn:NO atY:y width:w];
    y = [self addButton:@"Run VIP Bypass v3"       luaFunc:@"StartBypass_VIP_v3" atY:y width:w];
    y = [self addButton:@"Force Scan Players"      luaFunc:@"PlayerMapMarker.ScanAndUpdate" atY:y width:w];
    y = [self addButton:@"SDK Diagnostic Log"      luaFunc:@"__nyx_sdk_diag" atY:y width:w];

    _scroll.contentSize = CGSizeMake(w, y + 10.0);
}

- (CGFloat)addSectionHeader:(NSString*)text atY:(CGFloat)y width:(CGFloat)w {
    UILabel* lbl = [[UILabel alloc] initWithFrame:CGRectMake(4.0, y, w - 8.0, 18.0)];
    lbl.text = text;
    lbl.textColor = [UIColor colorWithRed:0.55 green:0.65 blue:0.80 alpha:1.0];
    lbl.font = [UIFont boldSystemFontOfSize:10.5];
    [_scroll addSubview:lbl];
    [lbl release];
    return y + 22.0;
}

- (CGFloat)addToggle:(NSString*)title luaPath:(NSString*)path defaultOn:(BOOL)defOn atY:(CGFloat)y width:(CGFloat)w {
    UIView* row = [[UIView alloc] initWithFrame:CGRectMake(0.0, y, w, 32.0)];
    row.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.04];
    row.layer.cornerRadius = 7.0;

    UILabel* lbl = [[UILabel alloc] initWithFrame:CGRectMake(10.0, 0.0, w - 70.0, 32.0)];
    lbl.text = title;
    lbl.textColor = [UIColor whiteColor];
    lbl.font = [UIFont systemFontOfSize:12.0];
    [row addSubview:lbl];
    [lbl release];

    UISwitch* sw = [[UISwitch alloc] initWithFrame:CGRectZero];
    sw.on = defOn;
    sw.transform = CGAffineTransformMakeScale(0.75, 0.75);
    sw.center = CGPointMake(w - 30.0, 16.0);
    sw.onTintColor = [UIColor colorWithRed:0.15 green:0.62 blue:1.0 alpha:1.0];
    sw.accessibilityIdentifier = path;
    [sw addTarget:self action:@selector(toggleChanged:) forControlEvents:UIControlEventValueChanged];
    [row addSubview:sw];
    [sw release];

    [_scroll addSubview:row];
    [row release];
    return y + 36.0;
}

- (CGFloat)addSlider:(NSString*)title luaPath:(NSString*)path min:(float)minV max:(float)maxV val:(float)curV atY:(CGFloat)y width:(CGFloat)w {
    UIView* row = [[UIView alloc] initWithFrame:CGRectMake(0.0, y, w, 46.0)];
    row.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.04];
    row.layer.cornerRadius = 7.0;

    UILabel* lbl = [[UILabel alloc] initWithFrame:CGRectMake(10.0, 3.0, w - 20.0, 16.0)];
    lbl.text = [NSString stringWithFormat:@"%@: %.0f", title, curV];
    lbl.textColor = [UIColor colorWithWhite:0.9 alpha:1.0];
    lbl.font = [UIFont systemFontOfSize:11.0];
    lbl.tag = 101;
    lbl.accessibilityLabel = title;
    [row addSubview:lbl];
    [lbl release];

    UISlider* sl = [[UISlider alloc] initWithFrame:CGRectMake(10.0, 20.0, w - 20.0, 22.0)];
    sl.minimumValue = minV;
    sl.maximumValue = maxV;
    sl.value = curV;
    sl.minimumTrackTintColor = [UIColor colorWithRed:0.15 green:0.62 blue:1.0 alpha:1.0];
    sl.accessibilityIdentifier = path;
    [sl addTarget:self action:@selector(sliderChanged:) forControlEvents:UIControlEventValueChanged];
    [row addSubview:sl];
    [sl release];

    [_scroll addSubview:row];
    [row release];
    return y + 50.0;
}

- (CGFloat)addButton:(NSString*)title luaFunc:(NSString*)funcPath atY:(CGFloat)y width:(CGFloat)w {
    UIButton* btn = [UIButton buttonWithType:UIButtonTypeCustom];
    btn.frame = CGRectMake(0.0, y, w, 32.0);
    btn.backgroundColor = [UIColor colorWithRed:0.14 green:0.48 blue:0.88 alpha:0.88];
    btn.layer.cornerRadius = 7.0;
    [btn setTitle:title forState:UIControlStateNormal];
    btn.titleLabel.font = [UIFont boldSystemFontOfSize:12.0];
    btn.accessibilityIdentifier = funcPath;
    [btn addTarget:self action:@selector(runButton:) forControlEvents:UIControlEventTouchUpInside];
    [_scroll addSubview:btn];
    return y + 36.0;
}

- (void)togglePanel {
    _expanded = !_expanded;
    _panel.hidden = !_expanded;
}

- (void)handlePan:(UIPanGestureRecognizer*)pan {
    CGPoint tr = [pan translationInView:self.view];
    CGPoint c = _floatBtn.center;
    CGRect b = self.view.bounds;
    c.x = MIN(MAX(c.x + tr.x, 24.0), b.size.width - 24.0);
    c.y = MIN(MAX(c.y + tr.y, 24.0), b.size.height - 24.0);
    _floatBtn.center = c;
    [pan setTranslation:CGPointZero inView:self.view];
}

- (void)toggleChanged:(UISwitch*)sw {
    NSString* pathCopy = [sw.accessibilityIdentifier copy];
    bool on = sw.isOn;
    dispatch_async(nyx_lua_queue(), ^{
        if (g_L) {
            if ([pathCopy isEqualToString:@"PlayerMapMarker.bActive"]) {
                lua_call_path(g_L, on ? "PlayerMapMarker.Start" : "PlayerMapMarker.Stop", true);
            } else {
                lua_set_bool(g_L, pathCopy.UTF8String, on);
                if ([pathCopy isEqualToString:@"XthrlenConfig.AimTouchHipIgKnock"]) {
                    lua_set_bool(g_L, "XthrlenConfig.AimTouchScopeIgKnock", on);
                } else if ([pathCopy isEqualToString:@"XthrlenConfig.AimTouchHipIgBot"]) {
                    lua_set_bool(g_L, "XthrlenConfig.AimTouchScopeIgBot", on);
                }
                if ([pathCopy hasPrefix:@"PlayerMapMarker."]) {
                    lua_call_path(g_L, "PlayerMapMarker.ScanAndUpdate", false);
                }
            }
        }
        [pathCopy release];
    });
}

- (void)sliderChanged:(UISlider*)sl {
    UILabel* lbl = (UILabel*)[sl.superview viewWithTag:101];
    if (lbl) {
        lbl.text = [NSString stringWithFormat:@"%@: %.0f", lbl.accessibilityLabel, sl.value];
    }
    NSString* pathCopy = [sl.accessibilityIdentifier copy];
    double val = (double)sl.value;
    dispatch_async(nyx_lua_queue(), ^{
        if (g_L) {
            lua_set_number(g_L, pathCopy.UTF8String, val);
            if ([pathCopy isEqualToString:@"XthrlenState.CustomTextData.AimTouchHipSpeed"]) {
                lua_set_number(g_L, "XthrlenState.CustomTextData.AimTouchScopeSpeed", val);
            }
        }
        [pathCopy release];
    });
}

- (void)runButton:(UIButton*)btn {
    NSString* fnCopy = [btn.accessibilityIdentifier copy];
    dispatch_async(nyx_lua_queue(), ^{
        if (g_L) {
            lua_call_path(g_L, fnCopy.UTF8String, true);
        }
        [fnCopy release];
    });
}

@end

// ══════════════════════════════════════════════════════════════════
// Public C Lifecycle API
// ══════════════════════════════════════════════════════════════════
static UIWindow*  g_menuWin = nil;
static NyxMenuVC* g_menuVC  = nil;

extern "C" {

void menu_create(lua_State* L) {
    if (L) {
        dispatch_sync(nyx_lua_queue(), ^{
            g_L = L;
        });
    }

    dispatch_async(dispatch_get_main_queue(), ^{
        @autoreleasepool {
            if (g_menuWin) return;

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

            NyxMenuWindow* win = nil;
            if (activeScene) {
                win = [[NyxMenuWindow alloc] initWithWindowScene:activeScene];
                win.frame = activeScene.coordinateSpace.bounds;
            } else {
                win = [[NyxMenuWindow alloc] initWithFrame:[UIScreen mainScreen].bounds];
            }

            sdk_set_screen_size((float)win.frame.size.width, (float)win.frame.size.height);

            win.windowLevel = UIWindowLevelAlert + 20.0;
            win.backgroundColor = [UIColor clearColor];

            NyxMenuVC* vc = [[NyxMenuVC alloc] init];
            win.rootViewController = vc;
            win.hidden = NO;

            g_menuWin = win;
            g_menuVC  = vc;
        }
    });
}

void menu_on_lua_state_ready(lua_State* L) {
    dispatch_async(nyx_lua_queue(), ^{
        g_L = L;

        lua_call_path(g_L, "StartBypass_VIP_v3", true);
        lua_call_path(g_L, "PlayerMapMarker.Start", true);

        if (g_espTimer) {
            dispatch_source_cancel(g_espTimer);
            dispatch_release(g_espTimer);
            g_espTimer = nil;
        }

        // True 60Hz (16.67ms) ESP + Aimbot V2 loop
        g_espTimer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, nyx_lua_queue());
        dispatch_source_set_timer(g_espTimer,
                                  dispatch_time(DISPATCH_TIME_NOW, 16666667ULL),
                                  16666667ULL,
                                  2000000ULL);
        dispatch_source_set_event_handler(g_espTimer, ^{
            bool expected = false;
            if (g_esp_busy.compare_exchange_strong(expected, true, std::memory_order_acquire)) {
                esp_tick();
            }
        });
        dispatch_resume(g_espTimer);
    });
}

void menu_destroy(void) {
    dispatch_sync(nyx_lua_queue(), ^{
        if (g_espTimer) {
            dispatch_source_cancel(g_espTimer);
            dispatch_release(g_espTimer);
            g_espTimer = nil;
        }
        g_L = NULL;
    });

    dispatch_async(dispatch_get_main_queue(), ^{
        @autoreleasepool {
            if (g_menuWin) {
                g_menuWin.hidden = YES;
                g_menuWin.rootViewController = nil;
                [g_menuWin release];
                g_menuWin = nil;
            }
            if (g_menuVC) {
                [g_menuVC release];
                g_menuVC = nil;
            }
        }
    });
}

} // extern "C"
