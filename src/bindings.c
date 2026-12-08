#include "lua.h"
#include "lauxlib.h"
#include "lualib.h"
#include "types.h"
#include "widgets.h"
#include <string.h>
#include <stdlib.h>

// Forward declare sdk functions (C ABI)
typedef struct SDK_APawn SDK_APawn;
typedef struct SDK_APlayerCharacter SDK_APlayerCharacter;

#ifdef __cplusplus
extern "C" {
#endif
    void   sdk_init(void);
    void*  sdk_get_local_pawn(void);
    int    sdk_get_all_players(void** outArray, int maxCount);
#ifdef __cplusplus
}
#endif

// Actor userdata
typedef struct { void* ptr; } ActorUD;

static int actor_get_team(lua_State* L) {
    ActorUD* a = (ActorUD*)luaL_checkudata(L, 1, "Actor");
    if (!a->ptr) { lua_pushinteger(L, -1); return 1; }
    // Use ProcessEvent via SDK (will be implemented in bindings_helpers)
    lua_pushinteger(L, 0);
    return 1;
}

static int actor_is_alive(lua_State* L) {
    ActorUD* a = (ActorUD*)luaL_checkudata(L, 1, "Actor");
    lua_pushboolean(L, a->ptr != NULL);
    return 1;
}

static int actor_get_loc(lua_State* L) {
    ActorUD* a = (ActorUD*)luaL_checkudata(L, 1, "Actor");
    if (!a->ptr) { lua_pushnil(L); return 1; }
    lua_newtable(L);
    lua_pushnumber(L, 0); lua_setfield(L, -2, "X");
    lua_pushnumber(L, 0); lua_setfield(L, -2, "Y");
    lua_pushnumber(L, 0); lua_setfield(L, -2, "Z");
    return 1;
}

static int actor_distance(lua_State* L) {
    (void)L;
    lua_pushinteger(L, 0);
    return 1;
}

static int actor_get_name(lua_State* L) {
    (void)L;
    lua_pushstring(L, "PLAYER");
    return 1;
}

static void push_actor(lua_State* L, void* obj) {
    if (!obj) { lua_pushnil(L); return; }
    ActorUD* ud = (ActorUD*)lua_newuserdata(L, sizeof(ActorUD));
    ud->ptr = obj;
    luaL_getmetatable(L, "Actor");
    lua_setmetatable(L, -2);
}

// ══════════════════════════════════════════════════════════════════
// slua / import stubs
// ══════════════════════════════════════════════════════════════════
static int l_stub_false(lua_State* L) { lua_pushboolean(L, 0); return 1; }
static int l_noop(lua_State* L) { (void)L; return 0; }

static int check_obj_valid(lua_State* L, int idx) {
    if (lua_islightuserdata(L, idx)) {
        return lua_touserdata(L, idx) != NULL;
    }
    if (lua_isuserdata(L, idx)) {
        void* ud = lua_touserdata(L, idx);
        if (!ud || lua_rawlen(L, idx) < sizeof(void*)) return 0;
        return (*(void**)ud) != NULL;
    }
    return !lua_isnil(L, idx);
}

static int l_slua_isvalid(lua_State* L) {
    lua_pushboolean(L, check_obj_valid(L, 1));
    return 1;
}

static int l_slua_loadobject(lua_State* L) {
    luaL_checkstring(L, 1);
    lua_newtable(L);
    return 1;
}

static int l_slua_array(lua_State* L) {
    (void)L;
    lua_newtable(L);
    return 1;
}

static int l_import(lua_State* L) {
    luaL_checkstring(L, 1);
    lua_newtable(L);
    lua_pushcfunction(L, l_stub_false);
    lua_setfield(L, -2, "IsDedicatedServer");
    return 1;
}

static int l_game_isvalid(lua_State* L) {
    lua_pushboolean(L, check_obj_valid(L, 1));
    return 1;
}

static int l_game_get_all(lua_State* L) {
    lua_newtable(L);
    void* players[256];
    int count = sdk_get_all_players(players, 256);
    for (int i = 0; i < count; i++) {
        push_actor(L, players[i]);
        lua_rawseti(L, -2, i + 1);
    }
    return 1;
}

static int l_gpd_local_char(lua_State* L) {
    push_actor(L, sdk_get_local_pawn());
    return 1;
}

static int l_gpd_all_chars(lua_State* L) {
    return l_game_get_all(L);
}

static int l_gpd_pc(lua_State* L) {
    void* p = sdk_get_local_pawn();
    if (p) lua_pushlightuserdata(L, p);
    else lua_pushnil(L);
    return 1;
}

// ══════════════════════════════════════════════════════════════════
// Register
// ══════════════════════════════════════════════════════════════════
void bindings_register(lua_State* L) {
    luaL_newmetatable(L, "Actor");
    lua_newtable(L);
    lua_pushcfunction(L, actor_get_team);   lua_setfield(L, -2, "GetTeamID");
    lua_pushcfunction(L, actor_is_alive);   lua_setfield(L, -2, "IsAlive");
    lua_pushcfunction(L, actor_get_loc);    lua_setfield(L, -2, "K2_GetActorLocation");
    lua_pushcfunction(L, actor_distance);   lua_setfield(L, -2, "GetDistanceTo");
    lua_pushcfunction(L, actor_get_name);   lua_setfield(L, -2, "GetPlayerNameSafety");
    lua_setfield(L, -2, "__index");
    lua_pop(L, 1);

    lua_newtable(L);
    lua_pushcfunction(L, l_slua_isvalid);   lua_setfield(L, -2, "isValid");
    lua_pushcfunction(L, l_slua_loadobject);lua_setfield(L, -2, "loadObject");
    lua_pushcfunction(L, l_slua_array);     lua_setfield(L, -2, "Array");
    lua_setglobal(L, "slua");

    lua_newtable(L);
    lua_pushcfunction(L, l_gpd_pc);
    lua_setfield(L, -2, "GetPlayerController");
    lua_setglobal(L, "slua_GameFrontendHUD");

    lua_register(L, "import", l_import);

    lua_newtable(L);
    lua_pushcfunction(L, l_game_isvalid);   lua_setfield(L, -2, "IsValid");
    lua_pushcfunction(L, l_stub_false);     lua_setfield(L, -2, "IsClassOf");
    lua_pushcfunction(L, l_game_get_all);   lua_setfield(L, -2, "GetAllPlayerPawns");
    lua_setglobal(L, "CGame");

    lua_newtable(L);
    lua_pushcfunction(L, l_game_isvalid);   lua_setfield(L, -2, "IsValid");
    lua_pushcfunction(L, l_stub_false);     lua_setfield(L, -2, "IsClassOf");
    lua_pushcfunction(L, l_game_get_all);   lua_setfield(L, -2, "GetAllPlayerPawns");
    lua_setglobal(L, "Game");

    lua_newtable(L);
    lua_pushcfunction(L, l_gpd_local_char); lua_setfield(L, -2, "GetPlayerCharacter");
    lua_pushcfunction(L, l_gpd_local_char); lua_setfield(L, -2, "GetLocalCharacter");
    lua_pushcfunction(L, l_gpd_all_chars);  lua_setfield(L, -2, "GetAllPlayerCharacters");
    lua_pushcfunction(L, l_gpd_pc);         lua_setfield(L, -2, "GetPlayerController");
    lua_pushcfunction(L, l_noop);           lua_setfield(L, -2, "AddCharacter");
    lua_pushcfunction(L, l_noop);           lua_setfield(L, -2, "RemoveCharacter");
    lua_setglobal(L, "GameplayData");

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

    lua_newtable(L); lua_setglobal(L, "UIManager");
    lua_newtable(L); lua_setglobal(L, "EventSystem");
    lua_newtable(L); lua_setglobal(L, "FuncUtil");
    lua_newtable(L); lua_setglobal(L, "CDataTable");

    lua_pushinteger(L, 1); lua_setglobal(L, "EVENTTYPE_INGAME_NORMAL");
}
