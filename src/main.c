#include <dispatch/dispatch.h>
#include "lua.h"
#include "lauxlib.h"
#include "lualib.h"
#include "ue.h"
#include "types.h"
#include "widgets.h"
#include "payload.h"
#include <os/log.h>
#include <pthread.h>
#include <unistd.h>

void bindings_register(lua_State* L);
void bindings_attach_actor_meta(lua_State* L);
void widgets_create_uiwindow(void);

static void run_script(void) {
    lua_State* L = luaL_newstate();
    if (!L) { os_log(OS_LOG_DEFAULT, "[ModeA] luaL_newstate failed"); return; }
    luaL_openlibs(L);

    types_register(L);
    widgets_register(L);
    bindings_register(L);
    bindings_attach_actor_meta(L);

    widgets_create_uiwindow();

    int rc = luaL_dostring(L, (const char*)script_lua);
    if (rc != LUA_OK) {
        const char* err = lua_tostring(L, -1);
        os_log(OS_LOG_DEFAULT, "[ModeA] script error: %{public}s", err ? err : "(nil)");
    } else {
        os_log(OS_LOG_DEFAULT, "[ModeA] script loaded OK (%u bytes)", script_lua_len);
    }
}

__attribute__((constructor))
static void init(void) {
    os_log(OS_LOG_DEFAULT, "[ModeA] dylib loaded");
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 15 * NSEC_PER_SEC),
                   dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        run_script();
    });
}
