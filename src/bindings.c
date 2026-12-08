#include "lua.h"
#include "lauxlib.h"
#include "lualib.h"
#include "ue.h"
#include "types.h"
#include "widgets.h"
#include <string.h>
#include <stdlib.h>
#include <stdio.h>

// ============ slua.isValid ============
static int l_slua_isValid(lua_State* L) {
    if (lua_isuserdata(L, 1)) {
        void* p = *(void**)lua_touserdata(L, 1);
        lua_pushboolean(L, p != NULL);
    } else {
        lua_pushboolean(L, !lua_isnil(L, 1));
    }
    return 1;
}

static int l_slua_loadObject(lua_State* L) {
    const char* path = luaL_checkstring(L, 1);
    // Return a placeholder table with a __path field
    lua_newtable(L);
    lua_pushstring(L, path);
    lua_setfield(L, -2, "__path");
    return 1;
}

static int l_slua_Array(lua_State* L) {
    lua_newtable(L);
    return 1;
}

// ============ import(path) ============
static int l_import(lua_State* L) {
    const char* path = luaL_checkstring(L, 1);
    lua_newtable(L);
    lua_pushstring(L, path);
    lua_setfield(L, -2, "__class");
    // common imports
    lua_pushcfunction(L, [](lua_State* L) -> int {
        // stub — real impl needs UE call
        lua_pushboolean(L, 0);
        return 1;
    });
    lua_setfield(L, -2, "IsDedicatedServer");
    return 1;
}

// ============ CGame / Game ============
static int l_game_isValid(lua_State* L) {
    if (lua_isuserdata(L, 1)) {
        void* p = *(void**)lua_touserdata(L, 1);
        lua_pushboolean(L, p != NULL);
    } else {
        lua_pushboolean(L, !lua_isnil(L, 1));
    }
    return 1;
}

static int l_game_isClassOf(lua_State* L) {
    lua_pushboolean(L, 0);  // simplified
    return 1;
}

static int l_game_getActorLocation(lua_State* L) {
    UObject* obj = (UObject*)lua_touserdata(L, 1);
    if (!obj) { lua_pushnil(L); return 1; }
    FVector v = ue_GetActorLocation(obj);
    types_push_vector(L, v);
    return 1;
}

static int l_game_getAllPlayerPawns(lua_State* L) {
    lua_newtable(L);
    // Iterate GUObjectArray, filter for BRPlayerCharacterBase
    int idx = 1;
    // simplified — real impl needs iteration helper (below)
    return 1;
}

static int l_cgame_newObject(lua_State* L) {
    // delegate to widgets.c NewObjectFromPath
    extern void widgets_register(lua_State* L);
    const char* path = luaL_checkstring(L, 1);
    if (strstr(path, "CanvasPanel") || strstr(path, "Border")
        || strstr(path, "TextBlock") || strstr(path, "Image")) {
        // Call the registered lua function
        lua_getglobal(L, "NewObjectFromPath");
        lua_pushvalue(L, 1);
        lua_call(L, 1, 1);
        return 1;
    }
    lua_pushnil(L);
    return 1;
}

// ============ GameplayData ============
static int l_gpd_getPlayerCharacter(lua_State* L) {
    // returns local player pawn
    UObject* pawn = ue_FindObject("BRPlayerCharacterBase", NULL);
    if (pawn) lua_pushlightuserdata(L, pawn);
    else lua_pushnil(L);
    return 1;
}

static int l_gpd_getLocalCharacter(lua_State* L) {
    return l_gpd_getPlayerCharacter(L);
}

static int l_gpd_getAllChars(lua_State* L) {
    lua_newtable(L);
    // iterate GUObjectArray
    void* arr = ue_GUObjectArray();
    if (!arr) return 1;
    void** chunks = *(void***)((uint8_t*)arr + 0x10);
    int32_t numElements = *(int32_t*)((uint8_t*)arr + 0x18);
    int idx = 1;
    for (int32_t i = 0; i < numElements; i++) {
        int32_t chunk = i >> 16, within = i & 0xFFFF;
        if (!chunks || !chunks[chunk]) continue;
        void** entries = (void**)chunks[chunk];
        if (!entries) continue;
        void* item = entries[within];
        if (!item) continue;
        UObject* obj = (UObject*)*(void**)item;
        if (!obj) continue;
        char clsName[256];
        ue_FNameToString(((UObject*)obj->Class)->Name, clsName, sizeof(clsName));
        if (strcmp(clsName, "BRPlayerCharacterBase") == 0) {
            lua_pushlightuserdata(L, obj);
            lua_rawseti(L, -2, idx++);
        }
    }
    return 1;
}

static int l_gpd_getGameState(lua_State* L) {
    UObject* gs = ue_FindObject("STExtraGameStateBase", NULL);
    if (gs) lua_pushlightuserdata(L, gs);
    else lua_pushnil(L);
    return 1;
}

static int l_gpd_getPC(lua_State* L) {
    UObject* pc = ue_FindObject("STExtraPlayerController", NULL);
    if (pc) lua_pushlightuserdata(L, pc);
    else lua_pushnil(L);
    return 1;
}

static int l_gpd_noop(lua_State* L) { return 0; }

// ============ Actor methods ============
static int l_actor_getTeamID(lua_State* L) {
    UObject* a = (UObject*)lua_touserdata(L, 1);
    lua_pushinteger(L, ue_GetTeamID(a));
    return 1;
}

static int l_actor_isAlive(lua_State* L) {
    UObject* a = (UObject*)lua_touserdata(L, 1);
    lua_pushboolean(L, ue_IsAlive(a));
    return 1;
}

static int l_actor_getLocation(lua_State* L) {
    UObject* a = (UObject*)lua_touserdata(L, 1);
    FVector v = ue_GetActorLocation(a);
    types_push_vector(L, v);
    return 1;
}

static int l_actor_getDistanceTo(lua_State* L) {
    UObject* a = (UObject*)lua_touserdata(L, 1);
    UObject* b = (UObject*)lua_touserdata(L, 2);
    lua_pushinteger(L, ue_GetDistance(a, b));
    return 1;
}

static int l_actor_getName(lua_State* L) {
    UObject* a = (UObject*)lua_touserdata(L, 1);
    if (a) {
        char buf[256];
        ue_FNameToString(a->Name, buf, sizeof(buf));
        lua_pushstring(L, buf);
    } else {
        lua_pushstring(L, "ROBOT");
    }
    return 1;
}

// ============ PC methods ============
static int l_pc_addGameTimer(lua_State* L) {
    // stub — needs timer queue
    lua_pushinteger(L, 1);  // fake handle
    return 1;
}

static int l_pc_removeGameTimer(lua_State* L) { return 0; }

static int l_pc_projectW2S(lua_State* L) {
    // Return a table with X, Y screen coords
    lua_newtable(L);
    lua_pushnumber(L, 0); lua_setfield(L, -2, "X");
    lua_pushnumber(L, 0); lua_setfield(L, -2, "Y");
    return 1;
}

static int l_pc_getViewportSize(lua_State* L) {
    lua_newtable(L);
    lua_pushinteger(L, 1170); lua_setfield(L, -2, "X");
    lua_pushinteger(L, 2532); lua_setfield(L, -2, "Y");
    return 1;
}

// ============ Register all ============
void bindings_register(lua_State* L) {
    // slua
    lua_newtable(L);
    #define T(n,f) lua_pushcfunction(L,f); lua_setfield(L,-2,n)
    T("isValid", l_slua_isValid);
    T("loadObject", l_slua_loadObject);
    T("Array", l_slua_Array);
    #undef T
    lua_setglobal(L, "slua");

    // slua_GameFrontendHUD
    lua_newtable(L);
    lua_pushcfunction(L, l_gpd_getPC);
    lua_setfield(L, -2, "GetPlayerController");
    lua_setglobal(L, "slua_GameFrontendHUD");

    // import
    lua_register(L, "import", l_import);

    // CGame
    lua_newtable(L);
    #define T(n,f) lua_pushcfunction(L,f); lua_setfield(L,-2,n)
    T("IsValid", l_game_isValid);
    T("IsClassOf", l_game_isClassOf);
    T("GetActorLocation", l_game_getActorLocation);
    T("GetAllPlayerPawns", l_game_getAllPlayerPawns);
    T("NewObjectFromPath", l_cgame_newObject);
    #undef T
    lua_setglobal(L, "CGame");

    // Game (alias)
    lua_newtable(L);
    #define T(n,f) lua_pushcfunction(L,f); lua_setfield(L,-2,n)
    T("IsValid", l_game_isValid);
    T("IsClassOf", l_game_isClassOf);
    T("GetActorLocation", l_game_getActorLocation);
    T("GetAllPlayerPawns", l_game_getAllPlayerPawns);
    #undef T
    lua_setglobal(L, "Game");

    // GameplayData
    lua_newtable(L);
    #define T(n,f) lua_pushcfunction(L,f); lua_setfield(L,-2,n)
    T("GetPlayerCharacter", l_gpd_getPlayerCharacter);
    T("GetLocalCharacter", l_gpd_getLocalCharacter);
    T("GetAllPlayerCharacters", l_gpd_getAllChars);
    T("GetGameState", l_gpd_getGameState);
    T("GetPlayerController", l_gpd_getPC);
    T("AddCharacter", l_gpd_noop);
    T("RemoveCharacter", l_gpd_noop);
    #undef T
    lua_setglobal(L, "GameplayData");

    // UEnums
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

    // stubs for the rest
    lua_newtable(L); lua_setglobal(L, "UIManager");
    lua_newtable(L); lua_setglobal(L, "EventSystem");
    lua_newtable(L); lua_setglobal(L, "FuncUtil");
    lua_newtable(L); lua_setglobal(L, "CDataTable");

    // PC methods on userdata — attach to metatable for slua_GameFrontendHUD
    // (in full impl, wrap PC in userdata metatable)

    // Constants
    lua_pushinteger(L, 1); lua_setglobal(L, "EVENTTYPE_INGAME_NORMAL");

    // slua.isValid as global helper (script calls slua.isValid)
    // already covered
}

// ============ Call actor methods from lua ============
// attach metatable to light userdata won't work — use wrapper
void bindings_attach_actor_meta(lua_State* L) {
    luaL_newmetatable(L, "Actor");
    lua_newtable(L);
    #define T(n,f) lua_pushcfunction(L,f); lua_setfield(L,-2,n)
    T("GetTeamID", l_actor_getTeamID);
    T("IsAlive", l_actor_isAlive);
    T("K2_GetActorLocation", l_actor_getLocation);
    T("GetDistanceTo", l_actor_getDistanceTo);
    T("GetPlayerNameSafety", l_actor_getName);
    #undef T
    lua_setfield(L, -2, "__index");
    lua_pop(L, 1);
}
