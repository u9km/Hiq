#include "ue.h"
#include "lua.h"
#include "lauxlib.h"
#include "lualib.h"

static int l_fvector_new(lua_State* L) {
    FVector v = {0, 0, 0};
    if (!lua_isnoneornil(L, 1)) v.X = luaL_checknumber(L, 1);
    if (!lua_isnoneornil(L, 2)) v.Y = luaL_checknumber(L, 2);
    if (!lua_isnoneornil(L, 3)) v.Z = luaL_checknumber(L, 3);
    lua_newtable(L);
    lua_pushnumber(L, v.X); lua_setfield(L, -2, "X");
    lua_pushnumber(L, v.Y); lua_setfield(L, -2, "Y");
    lua_pushnumber(L, v.Z); lua_setfield(L, -2, "Z");
    return 1;
}

static int l_fvector2d_new(lua_State* L) {
    float x = luaL_optnumber(L, 1, 0);
    float y = luaL_optnumber(L, 2, 0);
    lua_newtable(L);
    lua_pushnumber(L, x); lua_setfield(L, -2, "X");
    lua_pushnumber(L, y); lua_setfield(L, -2, "Y");
    return 1;
}

static int l_frotator_new(lua_State* L) {
    FRotator r = {0, 0, 0};
    if (!lua_isnoneornil(L, 1)) r.Pitch = luaL_checknumber(L, 1);
    if (!lua_isnoneornil(L, 2)) r.Yaw   = luaL_checknumber(L, 2);
    if (!lua_isnoneornil(L, 3)) r.Roll  = luaL_checknumber(L, 3);
    lua_newtable(L);
    lua_pushnumber(L, r.Pitch); lua_setfield(L, -2, "Pitch");
    lua_pushnumber(L, r.Yaw);   lua_setfield(L, -2, "Yaw");
    lua_pushnumber(L, r.Roll);  lua_setfield(L, -2, "Roll");
    return 1;
}

static int l_flinearcolor_new(lua_State* L) {
    float r = luaL_optnumber(L, 1, 1);
    float g = luaL_optnumber(L, 2, 1);
    float b = luaL_optnumber(L, 3, 1);
    float a = luaL_optnumber(L, 4, 1);
    lua_newtable(L);
    lua_pushnumber(L, r); lua_setfield(L, -2, "R");
    lua_pushnumber(L, g); lua_setfield(L, -2, "G");
    lua_pushnumber(L, b); lua_setfield(L, -2, "B");
    lua_pushnumber(L, a); lua_setfield(L, -2, "A");
    return 1;
}

FVector types_check_vector(lua_State* L, int idx) {
    FVector v = {0, 0, 0};
    if (!lua_istable(L, idx)) return v;
    lua_getfield(L, idx, "X"); v.X = lua_tonumber(L, -1); lua_pop(L, 1);
    lua_getfield(L, idx, "Y"); v.Y = lua_tonumber(L, -1); lua_pop(L, 1);
    lua_getfield(L, idx, "Z"); v.Z = lua_tonumber(L, -1); lua_pop(L, 1);
    return v;
}

FRotator types_check_rotator(lua_State* L, int idx) {
    FRotator r = {0, 0, 0};
    if (!lua_istable(L, idx)) return r;
    lua_getfield(L, idx, "Pitch"); r.Pitch = lua_tonumber(L, -1); lua_pop(L, 1);
    lua_getfield(L, idx, "Yaw");   r.Yaw   = lua_tonumber(L, -1); lua_pop(L, 1);
    lua_getfield(L, idx, "Roll");  r.Roll  = lua_tonumber(L, -1); lua_pop(L, 1);
    return r;
}

int types_push_vector(lua_State* L, FVector v) {
    lua_newtable(L);
    lua_pushnumber(L, v.X); lua_setfield(L, -2, "X");
    lua_pushnumber(L, v.Y); lua_setfield(L, -2, "Y");
    lua_pushnumber(L, v.Z); lua_setfield(L, -2, "Z");
    return 1;
}

int types_push_rotator(lua_State* L, FRotator r) {
    lua_newtable(L);
    lua_pushnumber(L, r.Pitch); lua_setfield(L, -2, "Pitch");
    lua_pushnumber(L, r.Yaw);   lua_setfield(L, -2, "Yaw");
    lua_pushnumber(L, r.Roll);  lua_setfield(L, -2, "Roll");
    return 1;
}

void types_register(lua_State* L) {
    lua_register(L, "FVector", l_fvector_new);
    lua_register(L, "FVector2D", l_fvector2d_new);
    lua_register(L, "FRotator", l_frotator_new);
    lua_register(L, "FLinearColor", l_flinearcolor_new);
    lua_register(L, "FSlateColor", l_flinearcolor_new);  // alias
}
