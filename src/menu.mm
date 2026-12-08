#import <UIKit/UIKit.h>
#include "menu.h"
#include "lua.h"
#include "lauxlib.h"
#include <os/log.h>
#include <string.h>
#include <stdlib.h>

// ══════════════════════════════════════════════════════════════════
// State
// ══════════════════════════════════════════════════════════════════
static lua_State*       g_L = NULL;
static dispatch_queue_t g_lua_q = NULL;
static NSTimer*         g_esp_timer = NULL;
static UIWindow*        g_menu_win = nil;
static UIButton*        g_fab = nil;
static UIView*          g_panel = nil;

// ══════════════════════════════════════════════════════════════════
// Lua path helpers
// ══════════════════════════════════════════════════════════════════
static int split_path(char* buf, char** tokens, int max) {
    int n = 0;
    char* p = buf;
    while (p && *p && n < max) {
        tokens[n++] = p;
        char* dot = strchr(p, '.');
        if (!dot) break;
        *dot = 0;
        p = dot + 1;
    }
    return n;
}

static int push_container_table(lua_State* L, char** tokens, int n) {
    if (n < 2) return 0;
    int start = 0;
    if (strcmp(tokens[0], "_G") == 0) {
        lua_pushglobaltable(L);
        start = 1;
    } else {
        lua_getglobal(L, tokens[0]);
        start = 1;
    }
    for (int i = start; i < n - 1; i++) {
        if (!lua_istable(L, -1)) { lua_pop(L, 1); return 0; }
        lua_getfield(L, -1, tokens[i]);
        lua_remove(L, -2);
    }
    if (!lua_istable(L, -1)) { lua_pop(L, 1); return 0; }
    return 1;
}

static void lua_set_bool(lua_State* L, const char* path, int value) {
    char buf[256];
    strncpy(buf, path, sizeof(buf) - 1);
    buf[sizeof(buf) - 1] = 0;
    char* tokens[16];
    int n = split_path(buf, tokens, 16);
    if (n < 2) return;
    if (!push_container_table(L, tokens, n)) return;
    lua_pushboolean(L, value);
    lua_setfield(L, -2, tokens[n - 1]);
    lua_pop(L, 1);
}

static int lua_get_bool(lua_State* L, const char* path) {
    char buf[256];
    strncpy(buf, path, sizeof(buf) - 1);
    buf[sizeof(buf) - 1] = 0;
    char* tokens[16];
    int n = split_path(buf, tokens, 16);
    if (n < 2) return 0;
    if (!push_container_table(L, tokens, n)) return 0;
    lua_getfield(L, -1, tokens[n - 1]);
    int v = lua_toboolean(L, -1);
    lua_pop(L, 2);
    return v;
}

static void lua_call_path(lua_State* L, const char* path) {
    char buf[256];
    strncpy(buf, path, sizeof(buf) - 1);
    buf[sizeof(buf) - 1] = 0;
    char* tokens[16];
    int n = split_path(buf, tokens, 16);
    if (n < 2) return;
    if (!push_container_table(L, tokens, n)) return;
    lua_getfield(L, -1, tokens[n - 1]);
    lua_remove(L, -2);
    if (!lua_isfunction(L, -1)) { lua_pop(L, 1); return; }
    if (lua_pcall(L, 0, 0, 0) != LUA_OK) {
        const char* err = lua_tostring(L, -1);
        os_log(OS_LOG_DEFAULT, "[NyxMenu] call '%{public}s' failed: %{public}s",
               path, err ? err : "?");
        lua_pop(L, 1);
    }
}

// ══════════════════════════════════════════════════════════════════
// Row model
// ══════════════════════════════════════════════════════════════════
typedef NS_ENUM(NSInteger, NyxRowKind) {
    NyxRowToggle,
    NyxRowButton,
};

@interface NyxRow : NSObject
@property (nonatomic, copy) NSString* title;
@property (nonatomic, copy) NSString* luaPath;
@property (nonatomic, copy) NSString* luaFunc;
@property (nonatomic, assign) NyxRowKind kind;
@end
@implementation NyxRow
@end

static NyxRow* mkToggle(NSString* title, NSString* path) {
    NyxRow* r = [NyxRow new];
    r.title = title; r.luaPath = path; r.kind = NyxRowToggle;
    return r;
}
static NyxRow* mkButton(NSString* title, NSString* func) {
    NyxRow* r = [NyxRow new];
    r.title = title; r.luaFunc = func; r.kind = NyxRowButton;
    return r;
}

@interface NyxSection : NSObject
@property (nonatomic, copy) NSString* title;
@property (nonatomic, strong) NSArray<NyxRow*>* rows;
@end
@implementation NyxSection
@end

static NSArray<NyxSection*>* buildSections(void) {
    NyxSection* esp = [NyxSection new];
    esp.title = @"ESP";
    esp.rows = @[
        mkToggle(@"ESP Master",   @"PlayerMapMarker.bUseScreenESP"),
        mkToggle(@"Boxes",        @"PlayerMapMarker.bUseESPBox"),
        mkToggle(@"Skeleton",     @"PlayerMapMarker.bUseSkeleton"),
        mkToggle(@"Snap Lines",   @"PlayerMapMarker.bUseSnapLines"),
        mkToggle(@"Distance",     @"PlayerMapMarker.bShowDistance"),
        mkToggle(@"HP Bar",       @"PlayerMapMarker.bUseHPBar"),
        mkToggle(@"Arrow Marker", @"PlayerMapMarker.bUseArrowMarker"),
        mkButton(@"Scan Once",    @"PlayerMapMarker.ScanAndUpdate"),
        mkButton(@"Stop ESP",     @"PlayerMapMarker.Stop"),
    ];

    NyxSection* aim = [NyxSection new];
    aim.title = @"Aimbot Config";
    aim.rows = @[
        mkToggle(@"Aim Enabled",     @"_G.XthrlenConfig.AimTouchEnable"),
        mkToggle(@"Hipfire",         @"_G.XthrlenConfig.AimTouchHipfire"),
        mkToggle(@"Scope All",       @"_G.XthrlenConfig.AimTouchScopeAll"),
        mkToggle(@"Hip Vis Check",   @"_G.XthrlenConfig.AimTouchHipVisCheck"),
        mkToggle(@"Scope Vis Check", @"_G.XthrlenConfig.AimTouchScopeVisCheck"),
    ];

    NyxSection* act = [NyxSection new];
    act.title = @"Actions";
    act.rows = @[
        mkButton(@"Start Bypass VIP v3", @"StartBypass_VIP_v3"),
        mkButton(@"Re-scan",            @"PlayerMapMarker.ScanAndUpdate"),
    ];

    return @[esp, aim, act];
}

// ══════════════════════════════════════════════════════════════════
// Panel
// ══════════════════════════════════════════════════════════════════
@interface NyxMenuPanel : UIView
@property (nonatomic, strong) NSArray<NyxSection*>* sections;
@end

@implementation NyxMenuPanel

- (instancetype)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:frame])) {
        self.backgroundColor = [UIColor colorWithRed:0.05 green:0.05 blue:0.08 alpha:0.95];
        self.layer.cornerRadius = 16;
        self.layer.borderColor = [UIColor colorWithRed:0.0 green:0.9 blue:1.0 alpha:1.0].CGColor;
        self.layer.borderWidth = 1.5;
        self.sections = buildSections();
        [self layoutContent];
    }
    return self;
}

- (void)layoutContent {
    UIScrollView* scroll = [[UIScrollView alloc] initWithFrame:self.bounds];
    scroll.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    [self addSubview:scroll];

    CGFloat pad = 12;
    CGFloat y = pad;

    UILabel* title = [[UILabel alloc] initWithFrame:CGRectMake(pad, y, self.bounds.size.width - 2*pad, 30)];
    title.text = @"✦ Nyx Mode A ✦";
    title.textColor = [UIColor colorWithRed:0.0 green:0.9 blue:1.0 alpha:1.0];
    title.font = [UIFont boldSystemFontOfSize:18];
    title.textAlignment = NSTextAlignmentCenter;
    [scroll addSubview:title];
    y += 38;

    for (NyxSection* sec in self.sections) {
        UILabel* header = [[UILabel alloc] initWithFrame:CGRectMake(pad, y, self.bounds.size.width - 2*pad, 22)];
        header.text = sec.title;
        header.textColor = [UIColor colorWithRed:1.0 green:0.8 blue:0.0 alpha:1.0];
        header.font = [UIFont boldSystemFontOfSize:14];
        [scroll addSubview:header];
        y += 26;

        for (NyxRow* row in sec.rows) {
            UIView* rowView = [[UIView alloc] initWithFrame:CGRectMake(pad, y, self.bounds.size.width - 2*pad, 38)];
            rowView.backgroundColor = [UIColor colorWithRed:0.13 green:0.13 blue:0.18 alpha:1.0];
            rowView.layer.cornerRadius = 8;

            UILabel* label = [[UILabel alloc] initWithFrame:CGRectMake(10, 0, rowView.bounds.size.width - 80, 38)];
            label.text = row.title;
            label.textColor = [UIColor whiteColor];
            label.font = [UIFont systemFontOfSize:13];
            [rowView addSubview:label];

            if (row.kind == NyxRowToggle) {
                UISwitch* sw = [[UISwitch alloc] initWithFrame:CGRectMake(rowView.bounds.size.width - 65, 4, 51, 31)];
                sw.transform = CGAffineTransformMakeScale(0.75, 0.75);
                sw.onTintColor = [UIColor colorWithRed:0.0 green:0.9 blue:1.0 alpha:1.0];
                sw.tag = (NSInteger)row;
                [sw addTarget:self action:@selector(toggleChanged:) forControlEvents:UIControlEventValueChanged];

                if (g_L && row.luaPath) {
                    NSString* path = row.luaPath;
                    __block int val = 0;
                    dispatch_sync(g_lua_q, ^{
                        val = lua_get_bool(g_L, path.UTF8String);
                    });
                    sw.on = val ? YES : NO;
                }
                [rowView addSubview:sw];
            } else {
                UIButton* btn = [UIButton buttonWithType:UIButtonTypeSystem];
                btn.frame = CGRectMake(rowView.bounds.size.width - 76, 5, 68, 28);
                btn.backgroundColor = [UIColor colorWithRed:0.0 green:0.7 blue:0.9 alpha:1.0];
                btn.layer.cornerRadius = 6;
                [btn setTitle:@"Run" forState:UIControlStateNormal];
                [btn setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
                btn.titleLabel.font = [UIFont boldSystemFontOfSize:12];
                btn.tag = (NSInteger)row;
                [btn addTarget:self action:@selector(runButton:) forControlEvents:UIControlEventTouchUpInside];
                [rowView addSubview:btn];
            }

            [scroll addSubview:rowView];
            y += 42;
        }
        y += 10;
    }

    scroll.contentSize = CGSizeMake(self.bounds.size.width, y + pad);
}

- (void)toggleChanged:(UISwitch*)sw {
    NyxRow* row = (NyxRow*)(void*)sw.tag;
    if (!row || !row.luaPath) return;

    NSString* path = row.luaPath;
    int on = sw.on ? 1 : 0;
    dispatch_async(g_lua_q, ^{
        if (g_L) {
            lua_set_bool(g_L, path.UTF8String, on);
            os_log(OS_LOG_DEFAULT, "[NyxMenu] %{public}s = %d",
                   path.UTF8String, on);
        }
    });
}

- (void)runButton:(UIButton*)btn {
    NyxRow* row = (NyxRow*)(void*)btn.tag;
    if (!row || !row.luaFunc) return;

    NSString* fn = row.luaFunc;
    dispatch_async(g_lua_q, ^{
        if (g_L) {
            os_log(OS_LOG_DEFAULT, "[NyxMenu] call %{public}s", fn.UTF8String);
            lua_call_path(g_L, fn.UTF8String);
        }
    });
}

@end

// ══════════════════════════════════════════════════════════════════
// FAB
// ══════════════════════════════════════════════════════════════════
static void fab_tapped(void);
static void show_panel(void);
static void hide_panel(void);

@interface NyxFAB : UIButton
@property (nonatomic, assign) BOOL didDrag;
@end

@implementation NyxFAB

- (instancetype)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:frame])) {
        self.backgroundColor = [UIColor colorWithRed:0.0 green:0.7 blue:0.9 alpha:0.95];
        self.layer.cornerRadius = frame.size.width / 2.0;
        self.layer.borderColor = [UIColor whiteColor].CGColor;
        self.layer.borderWidth = 2.0;
        self.layer.shadowColor = [UIColor blackColor].CGColor;
        self.layer.shadowOpacity = 0.5;
        self.layer.shadowRadius = 4.0;
        [self setTitle:@"N" forState:UIControlStateNormal];
        [self setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
        self.titleLabel.font = [UIFont boldSystemFontOfSize:22];
        self.didDrag = NO;
    }
    return self;
}

- (void)touchesBegan:(NSSet<UITouch*>*)touches withEvent:(UIEvent*)event {
    self.didDrag = NO;
    [super touchesBegan:touches withEvent:event];
}

- (void)touchesMoved:(NSSet<UITouch*>*)touches withEvent:(UIEvent*)event {
    self.didDrag = YES;
    UITouch* t = touches.anyObject;
    CGPoint p = [t locationInView:self.superview];
    CGFloat half = self.bounds.size.width / 2.0;
    CGFloat minX = half;
    CGFloat maxX = self.superview.bounds.size.width - half;
    CGFloat minY = 60 + half;
    CGFloat maxY = self.superview.bounds.size.height - half - 30;
    p.x = MAX(minX, MIN(maxX, p.x));
    p.y = MAX(minY, MIN(maxY, p.y));
    self.center = p;
    [super touchesMoved:touches withEvent:event];
}

- (void)touchesEnded:(NSSet<UITouch*>*)touches withEvent:(UIEvent*)event {
    [super touchesEnded:touches withEvent:event];
    if (!self.didDrag) {
        fab_tapped();
    }
}

@end

// ══════════════════════════════════════════════════════════════════
// Panel management
// ══════════════════════════════════════════════════════════════════
static void show_panel(void) {
    if (g_panel) return;
    CGRect screen = [UIScreen mainScreen].bounds;
    CGFloat w = MIN(screen.size.width - 40, 340);
    CGFloat h = MIN(screen.size.height - 160, 640);
    NyxMenuPanel* p = [[NyxMenuPanel alloc] initWithFrame:CGRectMake(
        (screen.size.width - w) / 2.0,
        (screen.size.height - h) / 2.0,
        w, h)];
    [g_menu_win.rootViewController.view addSubview:p];
    g_panel = p;
}

static void hide_panel(void) {
    if (!g_panel) return;
    [g_panel removeFromSuperview];
    g_panel = nil;
}

static void fab_tapped(void) {
    if (g_panel) hide_panel();
    else show_panel();
}

// ══════════════════════════════════════════════════════════════════
// ESP tick
// ══════════════════════════════════════════════════════════════════
static void esp_tick(void) {
    if (!g_L) return;
    lua_call_path(g_L, "PlayerMapMarker.ScanAndUpdate");
}

// ══════════════════════════════════════════════════════════════════
// Public API
// ══════════════════════════════════════════════════════════════════
void menu_on_lua_state_ready(lua_State* L) {
    g_L = L;
}

void menu_create(lua_State* L) {
    g_L = L;
    if (!g_lua_q) {
        g_lua_q = dispatch_queue_create("nyx.menu.lua", DISPATCH_QUEUE_SERIAL);
    }

    dispatch_async(dispatch_get_main_queue(), ^{
        UIWindow* w = [[UIWindow alloc] initWithFrame:[UIScreen mainScreen].bounds];
        w.windowLevel = UIWindowLevelAlert + 20;
        w.backgroundColor = [UIColor clearColor];
        UIViewController* vc = [[UIViewController alloc] init];
        vc.view.backgroundColor = [UIColor clearColor];
        w.rootViewController = vc;
        [w makeKeyAndVisible];
        g_menu_win = w;

        CGFloat s = 56;
        CGRect screen = [UIScreen mainScreen].bounds;
        NyxFAB* fab = [[NyxFAB alloc] initWithFrame:
            CGRectMake(screen.size.width - s - 20, 120, s, s)];
        [w.rootViewController.view addSubview:fab];
        g_fab = fab;

        os_log(OS_LOG_DEFAULT, "[NyxMenu] FAB created");
    });

    dispatch_async(dispatch_get_main_queue(), ^{
        if (g_esp_timer) [g_esp_timer invalidate];
        g_esp_timer = [NSTimer scheduledTimerWithTimeInterval:0.100
                                                      repeats:YES
                                                        block:^(NSTimer* _Nonnull t) {
            if (g_L) {
                dispatch_async(g_lua_q, ^{
                    esp_tick();
                });
            }
        }];
        os_log(OS_LOG_DEFAULT, "[NyxMenu] ESP timer started (10 Hz)");
    });
}

void menu_destroy(void) {
    dispatch_async(dispatch_get_main_queue(), ^{
        if (g_esp_timer) { [g_esp_timer invalidate]; g_esp_timer = nil; }
        hide_panel();
        if (g_fab) { [g_fab removeFromSuperview]; g_fab = nil; }
        if (g_menu_win) { g_menu_win.hidden = YES; g_menu_win = nil; }
        os_log(OS_LOG_DEFAULT, "[NyxMenu] destroyed");
    });
}
