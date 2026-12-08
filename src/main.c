#include "lua.h"
#include "lauxlib.h"
#include "lualib.h"
#include "types.h"
#include "widgets.h"
#include "menu.h"
#include "payload.h"
#include <os/log.h>
#include <dispatch/dispatch.h>

// ══════════════════════════════════════════════════════════════════
// Externals (from other translation units)
// ══════════════════════════════════════════════════════════════════
extern void bindings_register(lua_State* L);
extern void widgets_create_uiwindow(void);
extern void sdk_init(void);

// ══════════════════════════════════════════════════════════════════
// Globals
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
// SDK availability check
// ══════════════════════════════════════════════════════════════════
static int sdk_is_ready(void) {
    // Simple heuristic: check if GObjects was populated
    // (sdk_init returns void; we just verify the executable has been
    //  running long enough and no early failures occurred)
    extern int sdk_check_ready(void);
    return sdk_check_ready();
}

// ══════════════════════════════════════════════════════════════════
// Script execution
// ══════════════════════════════════════════════════════════════════
static void run_script(void) {
    os_log(OS_LOG_DEFAULT, "[ModeA] run_script start (attempt %d)", g_init_attempts + 1);
    g_init_attempts++;

    // 1. Verify SDK is accessible
    if (!sdk_is_ready()) {
        os_log(OS_LOG_DEFAULT, "[ModeA] SDK not ready yet");
        if (g_init_attempts < MAX_INIT_ATTEMPTS) {
            schedule_retry();
        } else {
            os_log(OS_LOG_DEFAULT, "[ModeA] giving up after %d attempts", MAX_INIT_ATTEMPTS);
        }
        return;
    }
    os_log(OS_LOG_DEFAULT, "[ModeA] SDK ready");

    // 2. Initialize SDK globals (idempotent)
    sdk_init();
    os_log(OS_LOG_DEFAULT, "[ModeA] SDK initialized");

    // 3. Create Lua state
    lua_State* L = luaL_newstate();
    if (!L) {
        os_log(OS_LOG_DEFAULT, "[ModeA] luaL_newstate FAILED");
        return;
    }
    luaL_openlibs(L);
    os_log(OS_LOG_DEFAULT, "[ModeA] lua_State created (L=%p)", L);

    // 4. Register our APIs
    os_log(OS_LOG_DEFAULT, "[ModeA] registering types");
    types_register(L);

    os_log(OS_LOG_DEFAULT, "[ModeA] registering widgets");
    widgets_register(L);

    os_log(OS_LOG_DEFAULT, "[ModeA] registering bindings");
    bindings_register(L);

    // 5. Create overlay window
    os_log(OS_LOG_DEFAULT, "[ModeA] creating overlay window");
    widgets_create_uiwindow();

    // 6. Execute the embedded script
    os_log(OS_LOG_DEFAULT, "[ModeA] executing script (%u bytes)", script_lua_len);
    int rc = luaL_dostring(L, (const char*)script_lua);
    if (rc != LUA_OK) {
        const char* err = lua_tostring(L, -1);
        os_log(OS_LOG_DEFAULT, "[ModeA] SCRIPT ERROR: %{public}s",
               err ? err : "(nil)");
        lua_close(L);
        return;
    }
    os_log(OS_LOG_DEFAULT, "[ModeA] script loaded OK");

    // 7. Store reference and notify menu
    g_L = L;
    menu_on_lua_state_ready(L);

    // 8. Create the menu UI (FAB + panel + ESP timer)
    os_log(OS_LOG_DEFAULT, "[ModeA] creating menu");
    menu_create(L);

    os_log(OS_LOG_DEFAULT, "[ModeA] initialization complete");
}

// ══════════════════════════════════════════════════════════════════
// Retry scheduling
// ══════════════════════════════════════════════════════════════════
static void schedule_retry(void) {
    int delay = 5 + g_init_attempts * 3;  // 8s, 11s, 14s, 17s...
    os_log(OS_LOG_DEFAULT, "[ModeA] retry in %d seconds", delay);
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, delay * NSEC_PER_SEC),
                   g_lua_queue, ^{
        @autoreleasepool {
            run_script();
        }
    });
}

// ══════════════════════════════════════════════════════════════════
// Constructor — runs when dylib loads
// ══════════════════════════════════════════════════════════════════
__attribute__((constructor))
static void nyx_init(void) {
    os_log(OS_LOG_DEFAULT, "══════════════════════════════════════");
    os_log(OS_LOG_DEFAULT, "  NyxAimbot Mode A — dylib loaded");
    os_log(OS_LOG_DEFAULT, "  script size: %u bytes", script_lua_len);
    os_log(OS_LOG_DEFAULT, "══════════════════════════════════════");

    // Create dedicated serial queue for all Lua work
    g_lua_queue = dispatch_queue_create("nyx.lua.main", DISPATCH_QUEUE_SERIAL);

    // Wait 20s for game to fully boot before touching anything.
    // PUBG loads a lot at startup; too early = crashes.
    os_log(OS_LOG_DEFAULT, "[ModeA] waiting 20s for game boot...");
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 20 * NSEC_PER_SEC),
                   g_lua_queue, ^{
        @autoreleasepool {
            run_script();
        }
    });
}

// ══════════════════════════════════════════════════════════════════
// Destructor (optional cleanup — most dylibs just leak on unload)
// ══════════════════════════════════════════════════════════════════
__attribute__((destructor))
static void nyx_cleanup(void) {
    os_log(OS_LOG_DEFAULT, "[ModeA] dylib unloading");
    if (g_L) {
        // Don't actually close the lua state — it might be referenced
        // by widgets/overlay that are still alive. Just null it.
        g_L = NULL;
    }
}
