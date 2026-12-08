#pragma once
#include "lua.h"
#include "ue.h"

void types_register(lua_State* L);
int  types_push_vector(lua_State* L, FVector v);
int  types_push_rotator(lua_State* L, FRotator r);
FVector types_check_vector(lua_State* L, int idx);
FRotator types_check_rotator(lua_State* L, int idx);
