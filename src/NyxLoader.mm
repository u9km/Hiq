#import <Foundation/Foundation.h>
#include <dlfcn.h>
#include "payload.h"

// protos — stubs فقط، التنفيذ داخل اللعبة
typedef struct lua_State lua_State;
extern "C" int   luaL_dostring(lua_State* L, const char* s);
extern "C" const char* lua_tolstring(lua_State* L, int idx, size_t* len);
extern "C" void  lua_settop(lua_State* L, int idx);

// يجيب lua_State من slua. جرّب أكثر من رمز — النسخ تختلف.
static lua_State* GetGameLuaState(void) {
    static void* h = NULL;
    if (!h) h = dlopen(NULL, RTLD_LAZY);

    // 1) slua::State::getState()  (mangled C++)
    typedef lua_State* (*getstate_fn)(void);
    getstate_fn fn = (getstate_fn)dlsym(h, "_ZN4slua5State8getStateEv");
    if (fn) return fn();

    // 2) بدائل شائعة
    fn = (getstate_fn)dlsym(h, "slua_get_state");
    if (fn) return fn();
    fn = (getstate_fn)dlsym(h, "GetSluaState");
    if (fn) return fn();

    return NULL;
}

static void NyxRunLua(void) {
    lua_State* L = GetGameLuaState();
    if (!L) {
        NSLog(@"[Nyx] lua_State not found — check symbol");
        return;
    }
    lua_settop(L, 0);
    int rc = luaL_dostring(L, (const char*)script_lua);
    if (rc != 0) {
        const char* err = lua_tolstring(L, -1, NULL);
        NSLog(@"[Nyx] lua error: %s", err ? err : "(nil)");
        lua_settop(L, 0);
    } else {
        NSLog(@"[Nyx] script executed");
    }
}

__attribute__((constructor))
static void nyx_init(void) {
    // نستنى 20 ثانية لين اللعبة تجهز slua + MainControlBaseUI
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(20 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        NyxRunLua();
    });

    // إعادة محاولة لو فشل (البعض يحمّل slua متأخر)
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(40 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        lua_State* L = GetGameLuaState();
        if (L) NyxRunLua();
    });
}
