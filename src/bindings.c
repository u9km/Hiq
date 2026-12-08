#include "lua.h"
#include "lauxlib.h"
#include "lualib.h"
#include "ue.h"
#include "types.h"
#include "widgets.h"
#include <string.h>
#include <stdlib.h>
#include <stdio.h>

// ══════════════════════════════════════════════════════════════════
// Actor userdata — wraps UObject*
// ══════════════════════════════════════════════════════════════════
typedef struct { UObject* ptr; } ActorUD;

static int actor_get_team(lua_State* L) {
    ActorUD* a = (ActorUD*)luaL_checkudata(L, 1, "Actor");
    lua_pushinteger(L, ue_GetTeamID(a->ptr));
    return 1;
}

static int actor_is_alive(lua_State* L) {
    ActorUD* a = (ActorUD*)luaL_checkudata(L, 1, "Actor");
    lua_pushboolean(L, ue_IsAlive(a->ptr));
    return 1;
}

static int actor_get_loc(lua_State* L) {
    ActorUD* a = (ActorUD*)luaL_checkudata(L, 1, "Actor");
    FVector v = ue_GetActorLocation(a->ptr);
    types_push_vector(L, v);
    return 1;
}

static int actor_distance(lua_State* L) {
    ActorUD* a = (ActorUD*)luaL_checkudata(L, 1, "Actor");
    ActorUD* b = (ActorUD*)luaL_checkudata(L, 2, "Actor");
    lua_pushinteger(L, ue_GetDistance(a->ptr, b->ptr));
    return 1;
}

static int actor_get_name(lua_State* L) {
    ActorUD* a = (ActorUD*)luaL_checkudata(L, 1, "Actor");
    if (!a->ptr) {
        lua_pushstring(L, "ROBOT");
        return 1;
    }
    char buf[256];
    ue_FNameToString(a->ptr->Name, buf, sizeof(buf));
    lua_pushstring(L, buf);
    return 1;
}

static void push_actor(lua_State* L, UObject* obj) {
    if (!obj) {
        lua_pushnil(L);
        return;
    }
    ActorUD* ud = (ActorUD*)lua_newuserdata(L, sizeof(ActorUD));
    ud->ptr = obj;
    luaL_getmetatable(L, "Actor");
    lua_setmetatable(L, -2);
}

// ══════════════════════════════════════════════════════════════════
// stubs — no lambdas, plain C functions
// ══════════════════════════════════════════════════════════════════
static int l_stub_false(lua_State* L) {
    lua_pushboolean(L, 0);
    return 1;
}

static int l_stub_true(lua_State* L) {
    lua_pushboolean(L, 1);
    return 1;
}

static int l_noop(lua_State* L) {
    (void)L;
    return 0;
}

static int l_return_zero(lua_State* L) {
    lua_pushinteger(L, 0);
    return 1;
}

static int l_return_empty_table(lua_State* L) {
    (void)L;
    lua_newtable(L);
    return 1;
}

// ══════════════════════════════════════════════════════════════════
// slua
// ══════════════════════════════════════════════════════════════════
static int l_slua_isvalid(lua_State* L) {
    int ok = 0;
    if (lua_isuserdata(L, 1)) {
        void* p = *(void**)lua_touserdata(L, 1);
        ok = (p != NULL);
    } else if (!lua_isnil(L, 1)) {
        ok = 1;
    }
    lua_pushboolean(L, ok);
    return 1;
}

static int l_slua_loadobject(lua_State* L) {
    const char* path = luaL_checkstring(L, 1);
    lua_newtable(L);
    lua_pushstring(L, path);
    lua_setfield(L, -2, "__path");
    return 1;
}

static int l_slua_array(lua_State* L) {
    (void)L;
    lua_newtable(L);
    return 1;
}

// ══════════════════════════════════════════════════════════════════
// import
// ══════════════════════════════════════════════════════════════════
static int l_import(lua_State* L) {
    const char* path = luaL_checkstring(L, 1);
    lua_newtable(L);
    lua_pushstring(L, path);
    lua_setfield(L, -2, "__class");
    lua_pushcfunction(L, l_stub_false);
    lua_setfield(L, -2, "IsDedicatedServer");
    return 1;
}

// ══════════════════════════════════════════════════════════════════
// Game / CGame
// ══════════════════════════════════════════════════════════════════
static int l_game_isvalid(lua_State* L) {
    int ok = 0;
    if (lua_isuserdata(L, 1)) {
        void* p = *(void**)lua_touserdata(L, 1);
        ok = (p != NULL);
    } else if (!lua_isnil(L, 1)) {
        ok = 1;
    }
    lua_pushboolean(L, ok);
    return 1;
}

static int l_game_isclassof(lua_State* L) {
    (void)L;
    lua_pushboolean(L, 0);
    return 1;
}

static int l_game_get_loc(lua_State* L) {
    ActorUD* a = (ActorUD*)luaL_checkudata(L, 1, "Actor");
    FVector v = ue_GetActorLocation(a->ptr);
    types_push_vector(L, v);
    return 1;
}

static int l_game_get_all(lua_State* L) {
    (void)L;
    lua_newtable(L);
    return 1;
}

static int l_cgame_newobject(lua_State* L) {
    const char* path = luaL_checkstring(L, 1);
    if (strstr(path, "CanvasPanel")) {
        lua_getglobal(L, "CanvasPanel");
        lua_call(L, 0, 1);
        return 1;
    }
    if (strstr(path, "Border")) {
        lua_getglobal(L, "Border");
        lua_call(L, 0, 1);
        return 1;
    }
    if (strstr(path, "TextBlock")) {
        lua_getglobal(L, "TextBlock");
        lua_call(L, 0, 1);
        return 1;
    }
    if (strstr(path, "Image")) {
        lua_getglobal(L, "Image");
        lua_call(L, 0, 1);
        return 1;
    }
    lua_pushnil(L);
    return 1;
}

// ══════════════════════════════════════════════════════════════════
// GameplayData
// ══════════════════════════════════════════════════════════════════
static int l_gpd_local_char(lua_State* L) {
    UObject* pawn = ue_FindObject("BRPlayerCharacterBase", NULL);
    push_actor(L, pawn);
    return 1;
}

static int l_gpd_all_chars(lua_State* L) {
    lua_newtable(L);
    void* arr = ue_GUObjectArray();
    if (!arr) return 1;

    void** chunks = *(void***)((uint8_t*)arr + 0x10);
    int32_t numElements = *(int32_t*)((uint8_t*)arr + 0x18);
    if (!chunks || numElements <= 0) return 1;

    int idx = 1;
    for (int32_t i = 0; i < numElements; i++) {
        int32_t chunk = i >> 16;
        int32_t within = i & 0xFFFF;
        if (!chunks[chunk]) continue;
        void** entries = (void**)chunks[chunk];
        if (!entries) continue;
        void* item = entries[within];
        if (!item) continue;
        UObject* obj = (UObject*)*(void**)item;
        if (!obj) continue;
        UObject* cls = (UObject*)obj->Class;
        if (!cls) continue;
        char clsName[256];
        ue_FNameToString(cls->Name, clsName, sizeof(clsName));
        if (strcmp(clsName, "BRPlayerCharacterBase") != 0) continue;
        push_actor(L, obj);
        lua_rawseti(L, -2, idx++);
    }
    return 1;
}

static int l_gpd_gamestate(lua_State* L) {
    UObject* gs = ue_FindObject("STExtraGameStateBase", NULL);
    if (gs) lua_pushlightuserdata(L, gs);
    else lua_pushnil(L);
    return 1;
}

static int l_gpd_pc(lua_State* L) {
    UObject* pc = ue_FindObject("STExtraPlayerController", NULL);
    if (pc) lua_pushlightuserdata(L, pc);
    else lua_pushnil(L);
    return 1;
}

// ══════════════════════════════════════════════════════════════════
// slua_GameFrontendHUD
// ══════════════════════════════════════════════════════════════════
static int l_hud_get_pc(lua_State* L) {
    return l_gpd_pc(L);
}

// ══════════════════════════════════════════════════════════════════
// register all
// ══════════════════════════════════════════════════════════════════
void bindings_register(lua_State* L) {
    // ── Actor metatable ──
    luaL_newmetatable(L, "Actor");
    lua_newtable(L);
    lua_pushcfunction(L, actor_get_team);       lua_setfield(L, -2, "GetTeamID");
    lua_pushcfunction(L, actor_is_alive);       lua_setfield(L, -2, "IsAlive");
    lua_pushcfunction(L, actor_get_loc);        lua_setfield(L, -2, "K2_GetActorLocation");
    lua_pushcfunction(L, actor_distance);       lua_setfield(L, -2, "GetDistanceTo");
    lua_pushcfunction(L, actor_get_name);       lua_setfield(L, -2, "GetPlayerNameSafety");
    lua_setfield(L, -2, "__index");
    lua_pop(L, 1);

    // ── slua ──
    lua_newtable(L);
    lua_pushcfunction(L, l_slua_isvalid);       lua_setfield(L, -2, "isValid");
    lua_pushcfunction(L, l_slua_loadobject);    lua_setfield(L, -2, "loadObject");
    lua_pushcfunction(L, l_slua_array);         lua_setfield(L, -2, "Array");
    lua_setglobal(L, "slua");

    // ── slua_GameFrontendHUD ──
    lua_newtable(L);
    lua_pushcfunction(L, l_hud_get_pc);
    lua_setfield(L, -2, "GetPlayerController");
    lua_setglobal(L, "slua_GameFrontendHUD");

    // ── import ──
    lua_register(L, "import", l_import);

    // ── CGame ──
    lua_newtable(L);
    lua_pushcfunction(L, l_game_isvalid);       lua_setfield(L, -2, "IsValid");
    lua_pushcfunction(L, l_game_isclassof);     lua_setfield(L, -2, "IsClassOf");
    lua_pushcfunction(L, l_game_get_loc);       lua_setfield(L, -2, "GetActorLocation");
    lua_pushcfunction(L, l_game_get_all);       lua_setfield(L, -2, "GetAllPlayerPawns");
    lua_pushcfunction(L, l_cgame_newobject);    lua_setfield(L, -2, "NewObjectFromPath");
    lua_setglobal(L, "CGame");

    // ── Game (alias) ──
    lua_newtable(L);
    lua_pushcfunction(L, l_game_isvalid);       lua_setfield(L, -2, "IsValid");
    lua_pushcfunction(L, l_game_isclassof);     lua_setfield(L, -2, "IsClassOf");
    lua_pushcfunction(L, l_game_get_loc);       lua_setfield(L, -2, "GetActorLocation");
    lua_pushcfunction(L, l_game_get_all);       lua_setfield(L, -2, "GetAllPlayerPawns");
    lua_setglobal(L, "Game");

    // ── GameplayData ──
    lua_newtable(L);
    lua_pushcfunction(L, l_gpd_local_char);     lua_setfield(L, -2, "GetPlayerCharacter");
    lua_pushcfunction(L, l_gpd_local_char);     lua_setfield(L, -2, "GetLocalCharacter");
    lua_pushcfunction(L, l_gpd_all_chars);      lua_setfield(L, -2, "GetAllPlayerCharacters");
    lua_pushcfunction(L, l_gpd_gamestate);      lua_setfield(L, -2, "GetGameState");
    lua_pushcfunction(L, l_gpd_pc);             lua_setfield(L, -2, "GetPlayerController");
    lua_pushcfunction(L, l_noop);               lua_setfield(L, -2, "AddCharacter");
    lua_pushcfunction(L, l_noop);               lua_setfield(L, -2, "RemoveCharacter");
    lua_setglobal(L, "GameplayData");

    // ── UEnums ──
    lua_newtable(L);
    lua_newtable(L);
    lua_pushinteger(L, 0); lua_setfield(L, -2, "Object");
    lua_pushinteger(L, 1); lua_setfield(L, -2, "Bool");
    lua_pushinteger(L, 2); lua_setfield(L, -2, "Int");
    lua_setfield(L, -2, "EPropertyClass");

    lua_newtable(L);
    lua_pushinteger(L, 0); lua_setfield(L, -2, "Visible");
    lua_pushinteger(L, 1); lua_setfield(L, -2, "Collapsed");
    lua_pushinteger(L, 2); lua_setfield(L, -2, "HitTestInvisible");
    lua_pushinteger(L, 3); lua_setfield(L, -2, "SelfHitTestInvisible");
    lua_setfield(L, -2, "ESlateVisibility");
    lua_setglobal(L, "UEnums");

    // ── stubs for the rest ──
    lua_newtable(L); lua_setglobal(L, "UIManager");
    lua_newtable(L); lua_setglobal(L, "EventSystem");
    lua_newtable(L); lua_setglobal(L, "FuncUtil");
    lua_newtable(L); lua_setglobal(L, "CDataTable");

    lua_pushinteger(L, 1); lua_setglobal(L, "EVENTTYPE_INGAME_NORMAL");
}
