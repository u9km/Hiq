#import <UIKit/UIKit.h>
#import <QuartzCore/QuartzCore.h>

extern "C" {
#include "menu.h"
#include "lua.h"
#include "lauxlib.h"
}

#include <atomic>
#include <math.h>
#include <os/log.h>
#include <stdlib.h>
#include <string.h>

// ══════════════════════════════════════════════════════════════════
// Theme Palette (Dark Glass + Cyan Neon)
// ══════════════════════════════════════════════════════════════════
static inline UIColor* nyx_accent(CGFloat a) {
    return [UIColor colorWithRed:0.00 green:0.86 blue:1.00 alpha:a];
}
static inline UIColor* nyx_bg_card(CGFloat a) {
    return [UIColor colorWithRed:0.11 green:0.12 blue:0.17 alpha:a];
}
static inline UIColor* nyx_bg_dark(CGFloat a) {
    return [UIColor colorWithRed:0.05 green:0.06 blue:0.09 alpha:a];
}
static inline UIColor* nyx_text_dim(void) {
    return [UIColor colorWithRed:0.62 green:0.66 blue:0.74 alpha:1.0];
}

static void nyx_haptic(UIImpactFeedbackStyle style) {
    UIImpactFeedbackGenerator* gen = [[UIImpactFeedbackGenerator alloc] initWithStyle:style];
    [gen prepare];
    [gen impactOccurred];
    [gen release];
}

// ══════════════════════════════════════════════════════════════════
// Thread-Safe State
// ══════════════════════════════════════════════════════════════════
static lua_State*        g_L          = NULL;
static std::atomic<bool> g_esp_busy   { false };
static NSTimer*          g_esp_timer  = nil;
static UIWindow*         g_menu_win   = nil;
static UIButton*         g_fab        = nil;
static UIView*           g_panel      = nil;

static dispatch_queue_t nyx_lua_queue(void) {
    static dispatch_queue_t q = NULL;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        q = dispatch_queue_create("nyx.menu.lua", DISPATCH_QUEUE_SERIAL);
    });
    return q;
}

// ══════════════════════════════════════════════════════════════════
// Safe Lua Path Helpers (supports global names & nested tables)
// ══════════════════════════════════════════════════════════════════
static int split_path(char* buf, char** tokens, int maxTokens) {
    int n = 0;
    char* p = buf;
    while (p && *p && n < maxTokens) {
        tokens[n++] = p;
        char* dot = strchr(p, '.');
        if (!dot) break;
        *dot = '\0';
        p = dot + 1;
    }
    return n;
}

static int push_container_table(lua_State* L, char** tokens, int n) {
    if (n < 2) return 0;
    if (strcmp(tokens[0], "_G") == 0) {
        lua_pushglobaltable(L);
    } else {
        lua_getglobal(L, tokens[0]);
    }
    for (int i = 1; i < n - 1; i++) {
        if (!lua_istable(L, -1)) {
            lua_pop(L, 1);
            return 0;
        }
        lua_getfield(L, -1, tokens[i]);
        lua_remove(L, -2);
    }
    if (!lua_istable(L, -1)) {
        lua_pop(L, 1);
        return 0;
    }
    return 1;
}

static void lua_set_bool(lua_State* L, const char* path, int value) {
    if (!L || !path || !path[0]) return;
    int top = lua_gettop(L);

    char buf[256];
    strncpy(buf, path, sizeof(buf) - 1);
    buf[sizeof(buf) - 1] = '\0';

    char* tokens[16];
    int n = split_path(buf, tokens, 16);
    if (n == 1) {
        lua_pushboolean(L, value);
        lua_setglobal(L, tokens[0]);
    } else if (n >= 2 && push_container_table(L, tokens, n)) {
        lua_pushboolean(L, value);
        lua_setfield(L, -2, tokens[n - 1]);
    }
    lua_settop(L, top);
}

static int lua_get_bool(lua_State* L, const char* path) {
    if (!L || !path || !path[0]) return 0;
    int top = lua_gettop(L);
    int result = 0;

    char buf[256];
    strncpy(buf, path, sizeof(buf) - 1);
    buf[sizeof(buf) - 1] = '\0';

    char* tokens[16];
    int n = split_path(buf, tokens, 16);
    if (n == 1) {
        lua_getglobal(L, tokens[0]);
        result = lua_toboolean(L, -1);
    } else if (n >= 2 && push_container_table(L, tokens, n)) {
        lua_getfield(L, -1, tokens[n - 1]);
        result = lua_toboolean(L, -1);
    }
    lua_settop(L, top);
    return result;
}

static void lua_call_path(lua_State* L, const char* path) {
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
            os_log(OS_LOG_DEFAULT, "[NyxMenu] call '%{public}s' failed: %{public}s",
                   path, err ? err : "?");
        }
    }
    lua_settop(L, top);
}

// ══════════════════════════════════════════════════════════════════
// Data Models (MRC-Safe)
// ══════════════════════════════════════════════════════════════════
typedef NS_ENUM(NSInteger, NyxRowKind) {
    NyxRowToggle = 0,
    NyxRowButton = 1,
};

@interface NyxRow : NSObject
@property (nonatomic, copy)   NSString*  title;
@property (nonatomic, copy)   NSString*  subtitle;
@property (nonatomic, copy)   NSString*  luaPath;
@property (nonatomic, copy)   NSString*  luaFunc;
@property (nonatomic, assign) NyxRowKind kind;
@property (nonatomic, assign) BOOL       destructive;
@end

@implementation NyxRow
- (void)dealloc {
    [_title release];
    [_subtitle release];
    [_luaPath release];
    [_luaFunc release];
    [super dealloc];
}
@end

static NyxRow* mkToggle(NSString* title, NSString* subtitle, NSString* path) {
    NyxRow* r = [[[NyxRow alloc] init] autorelease];
    r.title = title;
    r.subtitle = subtitle;
    r.luaPath = path;
    r.kind = NyxRowToggle;
    return r;
}

static NyxRow* mkButton(NSString* title, NSString* subtitle, NSString* func, BOOL destructive) {
    NyxRow* r = [[[NyxRow alloc] init] autorelease];
    r.title = title;
    r.subtitle = subtitle;
    r.luaFunc = func;
    r.kind = NyxRowButton;
    r.destructive = destructive;
    return r;
}

@interface NyxSection : NSObject
@property (nonatomic, copy)   NSString*          title;
@property (nonatomic, retain) NSArray<NyxRow*>*  rows;
@end

@implementation NyxSection
- (void)dealloc {
    [_title release];
    [_rows release];
    [super dealloc];
}
@end

static NSArray<NyxSection*>* buildSections(void) {
    NyxSection* esp = [[[NyxSection alloc] init] autorelease];
    esp.title = @"ESP";
    esp.rows = @[
        mkToggle(@"ESP Master",   @"Enable screen overlay",     @"PlayerMapMarker.bUseScreenESP"),
        mkToggle(@"Boxes",        @"Draw 2D bounding boxes",    @"PlayerMapMarker.bUseESPBox"),
        mkToggle(@"Skeleton",     @"Draw player bones",         @"PlayerMapMarker.bUseSkeleton"),
        mkToggle(@"Snap Lines",   @"Lines from screen edge",    @"PlayerMapMarker.bUseSnapLines"),
        mkToggle(@"Distance",     @"Show meter distance",       @"PlayerMapMarker.bShowDistance"),
        mkToggle(@"HP Bar",       @"Show player health bar",    @"PlayerMapMarker.bUseHPBar"),
        mkToggle(@"Arrow Marker", @"Off-screen direction",      @"PlayerMapMarker.bUseArrowMarker"),
        mkButton(@"Scan Once",    @"Force immediate refresh",   @"PlayerMapMarker.ScanAndUpdate", NO),
        mkButton(@"Stop ESP",     @"Disable active overlay",    @"PlayerMapMarker.Stop", YES),
    ];

    NyxSection* aim = [[[NyxSection alloc] init] autorelease];
    aim.title = @"Aimbot";
    aim.rows = @[
        mkToggle(@"Aim Enabled",     @"Master aimbot switch",      @"_G.XthrlenConfig.AimTouchEnable"),
        mkToggle(@"Hipfire",         @"Assist without scoping",    @"_G.XthrlenConfig.AimTouchHipfire"),
        mkToggle(@"Scope All",       @"Assist on all scopes",      @"_G.XthrlenConfig.AimTouchScopeAll"),
        mkToggle(@"Hip Vis Check",   @"Only visible hip targets",  @"_G.XthrlenConfig.AimTouchHipVisCheck"),
        mkToggle(@"Scope Vis Check", @"Only visible ADS targets",  @"_G.XthrlenConfig.AimTouchScopeVisCheck"),
    ];

    NyxSection* act = [[[NyxSection alloc] init] autorelease];
    act.title = @"Actions";
    act.rows = @[
        mkButton(@"Start Bypass VIP v3", @"Initialize bypass routine", @"StartBypass_VIP_v3", NO),
        mkButton(@"Re-scan Players",     @"Refresh player cache",      @"PlayerMapMarker.ScanAndUpdate", NO),
    ];

    return @[esp, aim, act];
}

// ══════════════════════════════════════════════════════════════════
// Forward declarations for Panel & Window
// ══════════════════════════════════════════════════════════════════
static void show_panel(void);
static void hide_panel(void);
static void fab_tapped(void);
static void clamp_views_to_bounds(CGSize size);

// ══════════════════════════════════════════════════════════════════
// Modern Glassmorphism Tabbed Menu Panel
// ══════════════════════════════════════════════════════════════════
@interface NyxMenuPanel : UIView
@property (nonatomic, retain) NSArray<NyxSection*>*  sections;
@property (nonatomic, retain) NSMutableArray<NyxRow*>* flatRows;
@property (nonatomic, retain) NSMutableArray<UIButton*>* tabButtons;
@property (nonatomic, retain) NSMutableArray<UIScrollView*>* tabScrolls;
@property (nonatomic, assign) NSInteger activeTab;
@end

@implementation NyxMenuPanel

- (void)dealloc {
    [_sections release];
    [_flatRows release];
    [_tabButtons release];
    [_tabScrolls release];
    [super dealloc];
}

- (instancetype)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:frame])) {
        self.backgroundColor = [UIColor clearColor];
        self.layer.cornerRadius = 18.0;
        self.layer.shadowColor = nyx_accent(1.0).CGColor;
        self.layer.shadowOpacity = 0.25;
        self.layer.shadowRadius = 14.0;
        self.layer.shadowOffset = CGSizeZero;

        self.sections   = buildSections();
        self.flatRows   = [NSMutableArray array];
        self.tabButtons = [NSMutableArray array];
        self.tabScrolls = [NSMutableArray array];
        self.activeTab  = 0;

        [self buildUI];
    }
    return self;
}

- (void)buildUI {
    CGFloat W = self.bounds.size.width;
    CGFloat H = self.bounds.size.height;

    // Clipped glass container
    UIView* container = [[[UIView alloc] initWithFrame:self.bounds] autorelease];
    container.backgroundColor = nyx_bg_dark(0.84);
    container.layer.cornerRadius = 18.0;
    container.layer.borderColor = nyx_accent(0.55).CGColor;
    container.layer.borderWidth = 1.25;
    container.clipsToBounds = YES;
    [self addSubview:container];

    UIBlurEffect* blur = [UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemUltraThinMaterialDark];
    UIVisualEffectView* blurView = [[[UIVisualEffectView alloc] initWithEffect:blur] autorelease];
    blurView.frame = container.bounds;
    blurView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    [container addSubview:blurView];

    // ── Header (Draggable) ──
    CGFloat headerH = 48.0;
    UIView* header = [[[UIView alloc] initWithFrame:CGRectMake(0, 0, W, headerH)] autorelease];
    header.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.04];
    [container addSubview:header];

    UIPanGestureRecognizer* pan = [[[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(handleHeaderPan:)] autorelease];
    [header addGestureRecognizer:pan];

    // Status dot
    UIView* dot = [[[UIView alloc] initWithFrame:CGRectMake(14, (headerH - 8.0) / 2.0, 8.0, 8.0)] autorelease];
    dot.backgroundColor = nyx_accent(1.0);
    dot.layer.cornerRadius = 4.0;
    dot.layer.shadowColor = nyx_accent(1.0).CGColor;
    dot.layer.shadowOpacity = 0.9;
    dot.layer.shadowRadius = 4.0;
    dot.layer.shadowOffset = CGSizeZero;
    [header addSubview:dot];

    UILabel* titleLbl = [[[UILabel alloc] initWithFrame:CGRectMake(28, 6, W - 76, 20)] autorelease];
    titleLbl.text = @"NYX  MODE A";
    titleLbl.textColor = [UIColor whiteColor];
    titleLbl.font = [UIFont boldSystemFontOfSize:15.0];
    [header addSubview:titleLbl];

    UILabel* subLbl = [[[UILabel alloc] initWithFrame:CGRectMake(28, 25, W - 76, 14)] autorelease];
    subLbl.text = @"iOS arm64 • Drag header to move";
    subLbl.textColor = nyx_text_dim();
    subLbl.font = [UIFont systemFontOfSize:10.5];
    [header addSubview:subLbl];

    UIButton* closeBtn = [UIButton buttonWithType:UIButtonTypeSystem];
    closeBtn.frame = CGRectMake(W - 38, (headerH - 28.0) / 2.0, 28.0, 28.0);
    closeBtn.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.09];
    closeBtn.layer.cornerRadius = 14.0;
    [closeBtn setTitle:@"✕" forState:UIControlStateNormal];
    [closeBtn setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    closeBtn.titleLabel.font = [UIFont boldSystemFontOfSize:13.0];
    [closeBtn addTarget:self action:@selector(closeTapped:) forControlEvents:UIControlEventTouchUpInside];
    [header addSubview:closeBtn];

    // ── Segmented Tab Bar ──
    CGFloat tabBarY = headerH + 8.0;
    CGFloat tabBarH = 34.0;
    CGFloat pad     = 12.0;
    UIView* tabBg = [[[UIView alloc] initWithFrame:CGRectMake(pad, tabBarY, W - 2 * pad, tabBarH)] autorelease];
    tabBg.backgroundColor = [UIColor colorWithWhite:0.0 alpha:0.35];
    tabBg.layer.cornerRadius = 10.0;
    tabBg.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.07].CGColor;
    tabBg.layer.borderWidth = 1.0;
    [container addSubview:tabBg];

    NSUInteger tabCount = self.sections.count;
    CGFloat tabW = (tabBg.bounds.size.width - 6.0) / (CGFloat)tabCount;
    for (NSUInteger i = 0; i < tabCount; i++) {
        NyxSection* sec = self.sections[i];
        UIButton* tb = [UIButton buttonWithType:UIButtonTypeSystem];
        tb.frame = CGRectMake(3.0 + i * tabW, 3.0, tabW, tabBarH - 6.0);
        tb.layer.cornerRadius = 7.5;
        tb.titleLabel.font = [UIFont boldSystemFontOfSize:12.5];
        [tb setTitle:sec.title forState:UIControlStateNormal];
        tb.tag = (NSInteger)i;
        [tb addTarget:self action:@selector(tabTapped:) forControlEvents:UIControlEventTouchUpInside];
        [tabBg addSubview:tb];
        [self.tabButtons addObject:tb];
    }

    // ── Content ScrollViews (one per tab) ──
    CGFloat contentY = tabBarY + tabBarH + 8.0;
    CGFloat contentH = H - contentY - 8.0;

    for (NSUInteger sIdx = 0; sIdx < tabCount; sIdx++) {
        NyxSection* sec = self.sections[sIdx];
        UIScrollView* scroll = [[[UIScrollView alloc] initWithFrame:CGRectMake(0, contentY, W, contentH)] autorelease];
        scroll.showsVerticalScrollIndicator = YES;
        scroll.indicatorStyle = UIScrollViewIndicatorStyleWhite;
        scroll.hidden = (sIdx != 0);

        CGFloat y = 4.0;
        for (NyxRow* row in sec.rows) {
            NSInteger rowIndex = (NSInteger)self.flatRows.count;
            [self.flatRows addObject:row];

            CGFloat rowH = 48.0;
            UIView* card = [[[UIView alloc] initWithFrame:CGRectMake(pad, y, W - 2 * pad, rowH)] autorelease];
            card.backgroundColor = nyx_bg_card(0.92);
            card.layer.cornerRadius = 11.0;
            card.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.06].CGColor;
            card.layer.borderWidth = 1.0;

            UILabel* lbl = [[[UILabel alloc] initWithFrame:CGRectMake(12, 7, card.bounds.size.width - 92, 18)] autorelease];
            lbl.text = row.title;
            lbl.textColor = [UIColor whiteColor];
            lbl.font = [UIFont systemFontOfSize:13.5 weight:UIFontWeightSemibold];
            [card addSubview:lbl];

            UILabel* sub = [[[UILabel alloc] initWithFrame:CGRectMake(12, 25, card.bounds.size.width - 92, 14)] autorelease];
            sub.text = row.subtitle;
            sub.textColor = nyx_text_dim();
            sub.font = [UIFont systemFontOfSize:11.0];
            [card addSubview:sub];

            if (row.kind == NyxRowToggle) {
                UISwitch* sw = [[[UISwitch alloc] initWithFrame:CGRectMake(card.bounds.size.width - 62, 8.5, 51, 31)] autorelease];
                sw.transform = CGAffineTransformMakeScale(0.80, 0.80);
                sw.onTintColor = nyx_accent(1.0);
                sw.tag = rowIndex;
                [sw addTarget:self action:@selector(toggleChanged:) forControlEvents:UIControlEventValueChanged];
                [card addSubview:sw];

                // Async initial sync (zero deadlock risk on Main Thread)
                if (row.luaPath) {
                    NSString* pathCopy = [[row.luaPath copy] autorelease];
                    dispatch_async(nyx_lua_queue(), ^{
                        int val = lua_get_bool(g_L, pathCopy.UTF8String);
                        dispatch_async(dispatch_get_main_queue(), ^{
                            sw.on = (val != 0);
                        });
                    });
                }
            } else {
                UIButton* btn = [UIButton buttonWithType:UIButtonTypeSystem];
                btn.frame = CGRectMake(card.bounds.size.width - 78, 9.0, 68, 30);
                btn.backgroundColor = row.destructive
                    ? [UIColor colorWithRed:0.86 green:0.22 blue:0.28 alpha:0.92]
                    : nyx_accent(0.90);
                btn.layer.cornerRadius = 8.0;
                [btn setTitle:@"Run" forState:UIControlStateNormal];
                [btn setTitleColor:(row.destructive ? [UIColor whiteColor] : [UIColor blackColor])
                          forState:UIControlStateNormal];
                btn.titleLabel.font = [UIFont boldSystemFontOfSize:12.5];
                btn.tag = rowIndex;
                [btn addTarget:self action:@selector(runButton:) forControlEvents:UIControlEventTouchUpInside];
                [card addSubview:btn];
            }

            [scroll addSubview:card];
            y += rowH + 8.0;
        }

        scroll.contentSize = CGSizeMake(W, y + 6.0);
        [container addSubview:scroll];
        [self.tabScrolls addObject:scroll];
    }

    [self selectTab:0];
}

- (void)selectTab:(NSInteger)index {
    if (index < 0 || index >= (NSInteger)self.sections.count) return;
    self.activeTab = index;
    for (NSInteger i = 0; i < (NSInteger)self.tabButtons.count; i++) {
        UIButton* tb = self.tabButtons[i];
        BOOL active = (i == index);
        tb.backgroundColor = active ? nyx_accent(0.92) : [UIColor clearColor];
        [tb setTitleColor:(active ? [UIColor blackColor] : nyx_text_dim())
                 forState:UIControlStateNormal];
        self.tabScrolls[i].hidden = !active;
    }
}

- (void)tabTapped:(UIButton*)sender {
    nyx_haptic(UIImpactFeedbackStyleLight);
    [self selectTab:sender.tag];
}

- (void)closeTapped:(UIButton*)sender {
    (void)sender;
    nyx_haptic(UIImpactFeedbackStyleLight);
    hide_panel();
}

- (void)handleHeaderPan:(UIPanGestureRecognizer*)pan {
    if (!self.superview) return;
    CGPoint delta = [pan translationInView:self.superview];
    [pan setTranslation:CGPointZero inView:self.superview];

    CGPoint c = self.center;
    c.x += delta.x;
    c.y += delta.y;

    CGRect bounds = self.superview.bounds;
    CGFloat halfW = self.bounds.size.width  * 0.5;
    CGFloat halfH = self.bounds.size.height * 0.5;
    c.x = MAX(halfW + 6.0, MIN(bounds.size.width  - halfW - 6.0, c.x));
    c.y = MAX(halfH + 6.0, MIN(bounds.size.height - halfH - 6.0, c.y));
    self.center = c;
}

- (void)toggleChanged:(UISwitch*)sw {
    if (sw.tag < 0 || sw.tag >= (NSInteger)self.flatRows.count) return;
    NyxRow* row = self.flatRows[sw.tag];
    if (!row.luaPath) return;

    nyx_haptic(UIImpactFeedbackStyleLight);
    NSString* pathCopy = [[row.luaPath copy] autorelease];
    int on = sw.on ? 1 : 0;

    dispatch_async(nyx_lua_queue(), ^{
        if (g_L) {
            lua_set_bool(g_L, pathCopy.UTF8String, on);
            os_log(OS_LOG_DEFAULT, "[NyxMenu] %{public}s = %d", pathCopy.UTF8String, on);
        }
    });
}

- (void)runButton:(UIButton*)btn {
    if (btn.tag < 0 || btn.tag >= (NSInteger)self.flatRows.count) return;
    NyxRow* row = self.flatRows[btn.tag];
    if (!row.luaFunc) return;

    nyx_haptic(UIImpactFeedbackStyleMedium);
    NSString* fnCopy = [[row.luaFunc copy] autorelease];

    // Visual tap confirmation
    [btn setTitle:@"OK ✓" forState:UIControlStateNormal];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.65 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        [btn setTitle:@"Run" forState:UIControlStateNormal];
    });

    dispatch_async(nyx_lua_queue(), ^{
        if (g_L) {
            os_log(OS_LOG_DEFAULT, "[NyxMenu] call %{public}s", fnCopy.UTF8String);
            lua_call_path(g_L, fnCopy.UTF8String);
        }
    });
}

@end

// ══════════════════════════════════════════════════════════════════
// Floating Action Button (FAB — Snap-to-Edge + Drag Threshold)
// ══════════════════════════════════════════════════════════════════
@interface NyxFAB : UIButton
@property (nonatomic, assign) CGPoint touchStartInSuper;
@property (nonatomic, assign) BOOL    didDrag;
@end

@implementation NyxFAB

- (instancetype)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:frame])) {
        self.backgroundColor = nyx_bg_dark(0.90);
        self.layer.cornerRadius = frame.size.width * 0.5;
        self.layer.borderColor = nyx_accent(0.95).CGColor;
        self.layer.borderWidth = 2.0;
        self.layer.shadowColor = nyx_accent(1.0).CGColor;
        self.layer.shadowOpacity = 0.55;
        self.layer.shadowRadius = 8.0;
        self.layer.shadowOffset = CGSizeZero;

        [self setTitle:@"N" forState:UIControlStateNormal];
        [self setTitleColor:nyx_accent(1.0) forState:UIControlStateNormal];
        self.titleLabel.font = [UIFont boldSystemFontOfSize:22.0];
        self.didDrag = NO;
    }
    return self;
}

- (void)touchesBegan:(NSSet<UITouch*>*)touches withEvent:(UIEvent*)event {
    self.didDrag = NO;
    UITouch* t = touches.anyObject;
    if (t && self.superview) {
        self.touchStartInSuper = [t locationInView:self.superview];
    }
    [UIView animateWithDuration:0.12 animations:^{
        self.transform = CGAffineTransformMakeScale(0.92, 0.92);
    }];
    [super touchesBegan:touches withEvent:event];
}

- (void)touchesMoved:(NSSet<UITouch*>*)touches withEvent:(UIEvent*)event {
    UITouch* t = touches.anyObject;
    if (!t || !self.superview) return;

    CGPoint p = [t locationInView:self.superview];
    CGFloat dx = p.x - self.touchStartInSuper.x;
    CGFloat dy = p.y - self.touchStartInSuper.y;
    if (!self.didDrag && hypot(dx, dy) > 8.0) {
        self.didDrag = YES;
    }

    if (self.didDrag) {
        UIEdgeInsets safe = self.superview.safeAreaInsets;
        CGFloat half = self.bounds.size.width * 0.5;
        CGFloat minX = safe.left + half + 8.0;
        CGFloat maxX = self.superview.bounds.size.width  - safe.right  - half - 8.0;
        CGFloat minY = safe.top  + half + 12.0;
        CGFloat maxY = self.superview.bounds.size.height - safe.bottom - half - 12.0;
        p.x = MAX(minX, MIN(maxX, p.x));
        p.y = MAX(minY, MIN(maxY, p.y));
        self.center = p;
    }
    [super touchesMoved:touches withEvent:event];
}

- (void)touchesEnded:(NSSet<UITouch*>*)touches withEvent:(UIEvent*)event {
    [super touchesEnded:touches withEvent:event];
    [UIView animateWithDuration:0.18 animations:^{
        self.transform = CGAffineTransformIdentity;
    }];

    if (!self.didDrag) {
        nyx_haptic(UIImpactFeedbackStyleLight);
        fab_tapped();
    } else if (self.superview) {
        // Magnetic snap to nearest horizontal edge
        UIEdgeInsets safe = self.superview.safeAreaInsets;
        CGFloat half = self.bounds.size.width * 0.5;
        CGFloat W = self.superview.bounds.size.width;
        CGFloat targetX = (self.center.x < W * 0.5)
            ? (safe.left + half + 10.0)
            : (W - safe.right - half - 10.0);

        [UIView animateWithDuration:0.28
                              delay:0.0
             usingSpringWithDamping:0.75
              initialSpringVelocity:0.4
                            options:UIViewAnimationOptionAllowUserInteraction
                         animations:^{
            self.center = CGPointMake(targetX, self.center.y);
        } completion:nil];
    }
}

- (void)touchesCancelled:(NSSet<UITouch*>*)touches withEvent:(UIEvent*)event {
    [super touchesCancelled:touches withEvent:event];
    [UIView animateWithDuration:0.15 animations:^{
        self.transform = CGAffineTransformIdentity;
    }];
}

@end

// ══════════════════════════════════════════════════════════════════
// Passthrough Window & Orientation-Aware Root ViewController
// ══════════════════════════════════════════════════════════════════
@interface NyxPassthroughWindow : UIWindow
@end

@implementation NyxPassthroughWindow
- (UIView*)hitTest:(CGPoint)point withEvent:(UIEvent*)event {
    UIView* hit = [super hitTest:point withEvent:event];
    if (!hit || hit == self || hit == self.rootViewController.view) {
        return nil; // Pass all background touches straight to the game
    }
    return hit;
}
@end

@interface NyxRootVC : UIViewController
@end

@implementation NyxRootVC
- (BOOL)prefersStatusBarHidden { return YES; }
- (BOOL)shouldAutorotate { return YES; }
- (UIInterfaceOrientationMask)supportedInterfaceOrientations { return UIInterfaceOrientationMaskAll; }

- (void)viewWillTransitionToSize:(CGSize)size
       withTransitionCoordinator:(id<UIViewControllerTransitionCoordinator>)coordinator {
    [super viewWillTransitionToSize:size withTransitionCoordinator:coordinator];
    [coordinator animateAlongsideTransition:^(id<UIViewControllerTransitionCoordinatorContext> ctx) {
        (void)ctx;
        clamp_views_to_bounds(size);
    } completion:nil];
}
@end

// ══════════════════════════════════════════════════════════════════
// Panel Management & Bounds Clamping
// ══════════════════════════════════════════════════════════════════
static void clamp_views_to_bounds(CGSize size) {
    if (g_fab) {
        CGFloat half = g_fab.bounds.size.width * 0.5;
        CGPoint c = g_fab.center;
        c.x = MAX(half + 10.0, MIN(size.width  - half - 10.0, c.x));
        c.y = MAX(half + 20.0, MIN(size.height - half - 20.0, c.y));
        g_fab.center = c;
    }
    if (g_panel) {
        CGFloat halfW = g_panel.bounds.size.width  * 0.5;
        CGFloat halfH = g_panel.bounds.size.height * 0.5;
        CGPoint c = g_panel.center;
        c.x = MAX(halfW + 6.0, MIN(size.width  - halfW - 6.0, c.x));
        c.y = MAX(halfH + 6.0, MIN(size.height - halfH - 6.0, c.y));
        g_panel.center = c;
    }
}

static void show_panel(void) {
    if (g_panel || !g_menu_win || !g_menu_win.rootViewController) return;

    CGRect bounds = g_menu_win.bounds;
    CGFloat w = MIN(bounds.size.width  - 28.0, 350.0);
    CGFloat h = MIN(bounds.size.height - 36.0, 420.0);

    NyxMenuPanel* p = [[NyxMenuPanel alloc] initWithFrame:CGRectMake(
        (bounds.size.width  - w) * 0.5,
        (bounds.size.height - h) * 0.5,
        w, h)];

    p.alpha = 0.0;
    p.transform = CGAffineTransformMakeScale(0.90, 0.90);
    [g_menu_win.rootViewController.view addSubview:p];
    g_panel = p; // owns +1 ref

    [UIView animateWithDuration:0.24
                          delay:0.0
         usingSpringWithDamping:0.80
          initialSpringVelocity:0.5
                        options:UIViewAnimationOptionAllowUserInteraction
                     animations:^{
        p.alpha = 1.0;
        p.transform = CGAffineTransformIdentity;
    } completion:nil];
}

static void hide_panel(void) {
    if (!g_panel) return;
    UIView* p = g_panel;
    g_panel = nil;

    [UIView animateWithDuration:0.16 animations:^{
        p.alpha = 0.0;
        p.transform = CGAffineTransformMakeScale(0.92, 0.92);
    } completion:^(BOOL finished) {
        (void)finished;
        [p removeFromSuperview];
        [p release];
    }];
}

static void fab_tapped(void) {
    if (g_panel) hide_panel();
    else show_panel();
}

static UIWindow* create_overlay_window(void) {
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

    NyxPassthroughWindow* w = nil;
    if (activeScene) {
        w = [[NyxPassthroughWindow alloc] initWithWindowScene:activeScene];
        w.frame = activeScene.coordinateSpace.bounds;
    } else {
        w = [[NyxPassthroughWindow alloc] initWithFrame:[UIScreen mainScreen].bounds];
    }

    w.windowLevel = UIWindowLevelAlert + 20.0;
    w.backgroundColor = [UIColor clearColor];

    NyxRootVC* vc = [[NyxRootVC alloc] init];
    vc.view.backgroundColor = [UIColor clearColor];
    w.rootViewController = vc;
    [vc release];

    w.hidden = NO; // Visible without stealing keyWindow from the game
    return w;
}

// ══════════════════════════════════════════════════════════════════
// ESP Tick (Backpressure-Protected)
// ══════════════════════════════════════════════════════════════════
static void esp_tick(void) {
    if (g_L) {
        lua_call_path(g_L, "PlayerMapMarker.ScanAndUpdate");
    }
    g_esp_busy.store(false, std::memory_order_release);
}

// ══════════════════════════════════════════════════════════════════
// Public C ABI
// ══════════════════════════════════════════════════════════════════
extern "C" {

void menu_on_lua_state_ready(lua_State* L) {
    dispatch_async(nyx_lua_queue(), ^{
        g_L = L;
    });
}

void menu_create(lua_State* L) {
    dispatch_async(nyx_lua_queue(), ^{
        g_L = L;
    });

    dispatch_async(dispatch_get_main_queue(), ^{
        if (!g_menu_win) {
            g_menu_win = create_overlay_window(); // +1 retained

            CGFloat s = 52.0;
            CGRect bounds = g_menu_win.bounds;
            NyxFAB* fab = [[NyxFAB alloc] initWithFrame:CGRectMake(
                bounds.size.width - s - 16.0,
                MIN(110.0, bounds.size.height * 0.25),
                s, s)];
            [g_menu_win.rootViewController.view addSubview:fab];
            g_fab = fab; // +1 retained

            os_log(OS_LOG_DEFAULT, "[NyxMenu] Passthrough overlay & FAB created");
        }

        if (g_esp_timer) {
            [g_esp_timer invalidate];
            [g_esp_timer release];
            g_esp_timer = nil;
        }

        NSTimer* timer = [NSTimer scheduledTimerWithTimeInterval:0.100
                                                         repeats:YES
                                                           block:^(NSTimer* _Nonnull t) {
            (void)t;
            bool expected = false;
            if (g_esp_busy.compare_exchange_strong(expected, true, std::memory_order_acq_rel)) {
                dispatch_async(nyx_lua_queue(), ^{
                    esp_tick();
                });
            }
        }];
        g_esp_timer = [timer retain];
        os_log(OS_LOG_DEFAULT, "[NyxMenu] ESP timer started (10 Hz)");
    });
}

void menu_destroy(void) {
    dispatch_async(nyx_lua_queue(), ^{
        g_L = NULL;
    });

    dispatch_async(dispatch_get_main_queue(), ^{
        if (g_esp_timer) {
            [g_esp_timer invalidate];
            [g_esp_timer release];
            g_esp_timer = nil;
        }
        if (g_panel) {
            [g_panel removeFromSuperview];
            [g_panel release];
            g_panel = nil;
        }
        if (g_fab) {
            [g_fab removeFromSuperview];
            [g_fab release];
            g_fab = nil;
        }
        if (g_menu_win) {
            g_menu_win.hidden = YES;
            g_menu_win.rootViewController = nil;
            [g_menu_win release];
            g_menu_win = nil;
        }
        g_esp_busy.store(false, std::memory_order_release);
        os_log(OS_LOG_DEFAULT, "[NyxMenu] destroyed cleanly");
    });
}

} // extern "C"
