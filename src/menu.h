#pragma once
#include "lua.h"

#ifdef __cplusplus
extern "C" {
#endif

void menu_create(lua_State* L);
void menu_destroy(void);
void menu_on_lua_state_ready(lua_State* L);

#ifdef __cplusplus
}
#endif
