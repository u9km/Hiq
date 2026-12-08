#include "lua.h"
#include "lauxlib.h"
#include "lualib.h"
#include "types.h"
#include "widgets.h"
#include "menu.h"
#include "nyxlog.h"
#include "payload.h"
#include <dispatch/dispatch.h>

// ══════════════════════════════════════════════════════════════════
// Externals from other TUs
// ══════════════════════════════════════════════════════════════════
extern void bindings_register(lua_State* L);
extern void widgets_create_uiwindow(void);
extern void sdk_init(void);
extern int  sdk_check_ready(void);

// ══════════════════════════════════════════════════════════════════
// State
// ══════════════════════════════════════════════════════════════════
static lua_State*       g_L = NULL;
static dispatch_queue_t g_lua_queue = NULL;
static int              g_init_attempts = 0;
static const int        MAX_INIT_ATTEMPTS = 5;

// ══════════════════════════════════════════════════════════════════
// Forward declarations
// ══════════════════════════════════════════════════════════════════
static void run_script(void);
static void schedule_retry(void);

// ══════════════════════════════════════════════════════════════════
// Main initialization flow
// ══════════════════════════════════════════════════════════════════
static void run_script(void) {
    g_init_attempts++;
    NyxLog("run_script start (attempt %d)", g_init_attempts);

    // ── 1. Verify SDK ──
    if (!sdk_check_ready()) {
        NyxLog("SDK not ready yet");
        if (g_init_attempts < MAX_INIT_ATTEMPTS) {
            schedule_retry();
        } else {
            NyxLog("giving up after %d attempts", MAX_INIT_ATTEMPTS);
        }
        return;
    }
    NyxLog("SDK ready");

    // ── 2. Init SDK globals ──
    sdk_init();
    NyxLog("SDK globals bound");

    // ── 3. Create Lua state ──
    lua_State* L = luaL_newstate();
    if (!L) {
        NyxLog("luaL_newstate FAILED");
        return;
    }
    luaL_openlibs(L);
    NyxLog("lua_State = %p", L);

    // ── 4. Register APIs ──
    types_register(L);
    NyxLog("types registered");

    widgets_register(L);
    NyxLog("widgets registered");

    bindings_register(L);
    NyxLog("bindings registered");

    // ── 5. Overlay window ──
    widgets_create_uiwindow();
    NyxLog("overlay window created");

    // ── 6. Execute script ──
    NyxLog("executing script (%u bytes)", script_lua_len);
    int rc = luaL_dostring(L, (const char*)script_lua);
    if (rc != LUA_OK) {
        const char* err = lua_tostring(L, -1);
        NyxLog("SCRIPT ERROR: %s", err ? err : "(nil)");
        lua_close(L);
        return;
    }
    NyxLog("script loaded OK");

    // ── 7. Boot ──
    g_L = L;
    menu_on_lua_state_ready(L);

    menu_create(L);
    NyxLog("initialization complete ✓");
}

static void schedule_retry(void) {
    int delay = 5 + g_init_attempts * 3;
    NyxLog("retry in %d s", delay);
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)delay * NSEC_PER_SEC),
                   g_lua_queue, ^{
        @autoreleasepool { run_script(); }
    });
}

// ══════════════════════════════════════════════════════════════════
// Constructor
// ══════════════════════════════════════════════════════════════════
__attribute__((constructor))
static void nyx_init(void) {
    // Logging must be ready before anything else
    NyxLogInit();

    // Optional: set webhook (uncomment + paste URL from webhook.site)
    // NyxLogSetWebhook("https://webhook.site/YOUR-UUID-HERE");

    NyxLog("══════════════════════════════════════");
    NyxLog("  NyxAimbot Mode A — dylib loaded");
    NyxLog("  script size: %u bytes", script_lua_len);
    NyxLog("══════════════════════════════════════");

    g_lua_queue = dispatch_queue_create("nyx.lua.main", DISPATCH_QUEUE_SERIAL);

    NyxLog("waiting 20s for game boot...");
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 20 * NSEC_PER_SEC),
                   g_lua_queue, ^{
        @autoreleasepool { run_script(); }
    });
}

// ══════════════════════════════════════════════════════════════════
// Destructor
// ══════════════════════════════════════════════════════════════════
__attribute__((destructor))
static void nyx_cleanup(void) {
    NyxLog("dylib unloading");
    g_L = NULL;
}
