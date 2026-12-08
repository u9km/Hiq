// src/main.c — Crash-safe iOS dylib entrypoint & Lua bootstrapper
#import <Foundation/Foundation.h>
#include "lua.h"
#include "lauxlib.h"
#include "lualib.h"
#include "types.h"
#include "widgets.h"
#include "menu.h"
#include "nyxlog.h"
#include "payload.h"
#include <dispatch/dispatch.h>
#include <stdatomic.h>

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
static lua_State*       g_L               = NULL;
static dispatch_queue_t g_boot_queue      = NULL;
static atomic_bool      g_booted          = ATOMIC_VAR_INIT(false);
static atomic_bool      g_unloading       = ATOMIC_VAR_INIT(false);
static int              g_init_attempts   = 0;
static const int        MAX_INIT_ATTEMPTS = 20;

static void run_script(void);
static void schedule_retry(void);

// ══════════════════════════════════════════════════════════════════
// Helper: Run a block safely on the Main Thread
// ══════════════════════════════════════════════════════════════════
static void run_on_main_sync(dispatch_block_t block) {
    if ([NSThread isMainThread]) {
        block();
    } else {
        dispatch_sync(dispatch_get_main_queue(), block);
    }
}

// ══════════════════════════════════════════════════════════════════
// Main Initialization Flow (runs on g_boot_queue)
// ══════════════════════════════════════════════════════════════════
static void run_script(void) {
    if (atomic_load(&g_unloading) || atomic_load(&g_booted)) return;

    g_init_attempts++;
    NyxLog("run_script start (attempt %d/%d)", g_init_attempts, MAX_INIT_ATTEMPTS);

    // 1. Bind & verify SDK globals
    if (g_init_attempts == 1) {
        sdk_init();
    }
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

    // 2. Create Lua VM
    lua_State* L = luaL_newstate();
    if (!L) {
        NyxLog("luaL_newstate FAILED");
        return;
    }
    luaL_openlibs(L);
    NyxLog("lua_State = %p", (void*)L);

    // 3. Register C APIs
    types_register(L);
    widgets_register(L);
    bindings_register(L);
    NyxLog("Lua APIs registered");

    // 4. Create overlay window safely on Main Thread before script executes
    run_on_main_sync(^{
        widgets_create_uiwindow();
    });
    NyxLog("overlay window ready");

    // 5. Execute payload using exact length (xxd -i is NOT null-terminated)
    if (script_lua_len == 0) {
        NyxLog("SCRIPT ERROR: empty payload");
        lua_close(L);
        return;
    }

    NyxLog("loading script (%u bytes)...", script_lua_len);
    int rc = luaL_loadbuffer(L, (const char*)script_lua, (size_t)script_lua_len, "@script.lua");
    if (rc == LUA_OK) {
        rc = lua_pcall(L, 0, 0, 0);
    }
    if (rc != LUA_OK) {
        const char* err = lua_tostring(L, -1);
        NyxLog("SCRIPT ERROR: %s", err ? err : "(nil)");
        lua_pop(L, 1);
        lua_close(L);
        return;
    }
    NyxLog("script loaded OK");

    // 6. Hand off Lua state to menu/ESP runtime
    g_L = L;
    atomic_store(&g_booted, true);

    menu_on_lua_state_ready(L);
    menu_create(L);
    NyxLog("initialization complete");
}

static void schedule_retry(void) {
    if (atomic_load(&g_unloading)) return;
    int delay = (g_init_attempts < 5) ? 4 : 6;
    NyxLog("retry in %d s", delay);
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)delay * NSEC_PER_SEC),
                   g_boot_queue, ^{
        @autoreleasepool {
            run_script();
        }
    });
}

// ══════════════════════════════════════════════════════════════════
// Constructor (Minimal — zero UIKit/Foundation calls during dyld load)
// ══════════════════════════════════════════════════════════════════
__attribute__((constructor))
static void nyx_init(void) {
    g_boot_queue = dispatch_queue_create("nyx.lua.boot", DISPATCH_QUEUE_SERIAL);

    // Wait 4s so UIApplication & UIWindowScene finish launching before creating log UI
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)4 * NSEC_PER_SEC),
                   g_boot_queue, ^{
        @autoreleasepool {
            if (atomic_load(&g_unloading)) return;

            NyxLogInit();
            // Optional: NyxLogSetWebhook("https://webhook.site/YOUR-UUID-HERE");

            NyxLog("══════════════════════════════════════");
            NyxLog("  NyxAimbot Mode A — dylib loaded");
            NyxLog("  script size: %u bytes", script_lua_len);
            NyxLog("══════════════════════════════════════");
            NyxLog("waiting 16s for game engine boot...");

            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)16 * NSEC_PER_SEC),
                           g_boot_queue, ^{
                @autoreleasepool {
                    run_script();
                }
            });
        }
    });
}

// ══════════════════════════════════════════════════════════════════
// Destructor
// ══════════════════════════════════════════════════════════════════
__attribute__((destructor))
static void nyx_cleanup(void) {
    atomic_store(&g_unloading, true);
    menu_destroy();
    g_L = NULL;
}
