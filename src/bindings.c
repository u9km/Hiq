// src/bindings.c — Safe Lua 5.4 <-> SDK C ABI bindings + Full GameLua Module Support
#include "lua.h"
#include "lauxlib.h"
#include "lualib.h"
#include "types.h"
#include "widgets.h"
#include "nyxlog.h"
#include <math.h>
#include <string.h>
#include <stdlib.h>

#ifdef __cplusplus
extern "C" {
#endif
    void   sdk_init(void);
    int    sdk_check_ready(void);
    void*  sdk_get_world(void);
    void*  sdk_get_local_controller(void);
    void*  sdk_get_local_pawn(void);
    int    sdk_get_all_players(void** outArray, int maxCount);
    void   sdk_get_actor_location(void* actor, float out[3]);
    void   sdk_get_actor_name(void* actor, char* outBuf, int bufSize);
    void   sdk_get_control_rotation(void* pawn, float out[3]);
    void   sdk_set_control_rotation(void* pawn, float pitch, float yaw, float roll);
    void*  sdk_get_player_state(void* pawn);
    int    sdk_is_alive(void* pawn);
#ifdef __cplusplus
}
#endif

#define MT_ACTOR "Actor"
#define MT_PC    "PlayerController"

// ══════════════════════════════════════════════════════════════════
// Userdata Helpers
// ══════════════════════════════════════════════════════════════════
typedef struct {
    void* ptr;
} ActorUD;

static void* get_obj_ptr(lua_State* L, int idx) {
    ActorUD* ud = (ActorUD*)luaL_testudata(L, idx, MT_ACTOR);
    if (ud) return ud->ptr;
    ud = (ActorUD*)luaL_testudata(L, idx, MT_PC);
    if (ud) return ud->ptr;
    if (lua_islightuserdata(L, idx)) {
        return lua_touserdata(L, idx);
    }
    return NULL;
}

static void push_actor(lua_State* L, void* obj) {
    if (!obj) {
        lua_pushnil(L);
        return;
    }
    ActorUD* ud = (ActorUD*)lua_newuserdata(L, sizeof(ActorUD));
    ud->ptr = obj;
    luaL_getmetatable(L, MT_ACTOR);
    lua_setmetatable(L, -2);
}

static void push_pc(lua_State* L, void* obj) {
    if (!obj) {
        lua_pushnil(L);
        return;
    }
    ActorUD* ud = (ActorUD*)lua_newuserdata(L, sizeof(ActorUD));
    ud->ptr = obj;
    luaL_getmetatable(L, MT_PC);
    lua_setmetatable(L, -2);
}

static void push_vec3_table(lua_State* L, float x, float y, float z) {
    lua_createtable(L, 0, 3);
    lua_pushnumber(L, (lua_Number)x); lua_setfield(L, -2, "X");
    lua_pushnumber(L, (lua_Number)y); lua_setfield(L, -2, "Y");
    lua_pushnumber(L, (lua_Number)z); lua_setfield(L, -2, "Z");
}

static void push_rot_table(lua_State* L, float pitch, float yaw, float roll) {
    lua_createtable(L, 0, 3);
    lua_pushnumber(L, (lua_Number)pitch); lua_setfield(L, -2, "Pitch");
    lua_pushnumber(L, (lua_Number)yaw);   lua_setfield(L, -2, "Yaw");
    lua_pushnumber(L, (lua_Number)roll);  lua_setfield(L, -2, "Roll");
}

// ══════════════════════════════════════════════════════════════════
// Actor & PlayerController Methods
// ══════════════════════════════════════════════════════════════════
static int obj_eq(lua_State* L) {
    void* a = get_obj_ptr(L, 1);
    void* b = get_obj_ptr(L, 2);
    lua_pushboolean(L, a != NULL && a == b);
    return 1;
}

static int obj_tostring(lua_State* L) {
    void* p = get_obj_ptr(L, 1);
    lua_pushfstring(L, "UObject(%p)", p);
    return 1;
}

static int actor_get_team(lua_State* L) {
    void* ptr = get_obj_ptr(L, 1);
    if (!ptr) {
        lua_pushinteger(L, -1);
        return 1;
    }
    lua_pushinteger(L, 0);
    return 1;
}

static int actor_is_alive(lua_State* L) {
    void* ptr = get_obj_ptr(L, 1);
    lua_pushboolean(L, ptr != NULL && sdk_is_alive(ptr));
    return 1;
}

static int actor_is_dead(lua_State* L) {
    void* ptr = get_obj_ptr(L, 1);
    lua_pushboolean(L, ptr == NULL || !sdk_is_alive(ptr));
    return 1;
}

static int actor_get_loc(lua_State* L) {
    void* ptr = get_obj_ptr(L, 1);
    if (!ptr) {
        push_vec3_table(L, 0.0f, 0.0f, 0.0f);
        return 1;
    }
    float loc[3] = {0.0f, 0.0f, 0.0f};
    sdk_get_actor_location(ptr, loc);
    push_vec3_table(L, loc[0], loc[1], loc[2]);
    return 1;
}

static int actor_distance(lua_State* L) {
    void* a = get_obj_ptr(L, 1);
    void* b = get_obj_ptr(L, 2);
    if (!a || !b) {
        lua_pushnumber(L, 0.0);
        return 1;
    }
    float la[3] = {0.0f, 0.0f, 0.0f};
    float lb[3] = {0.0f, 0.0f, 0.0f};
    sdk_get_actor_location(a, la);
    sdk_get_actor_location(b, lb);
    float dx = la[0] - lb[0];
    float dy = la[1] - lb[1];
    float dz = la[2] - lb[2];
    lua_pushnumber(L, (lua_Number)sqrtf(dx * dx + dy * dy + dz * dz));
    return 1;
}

static int actor_get_name(lua_State* L) {
    void* ptr = get_obj_ptr(L, 1);
    if (!ptr) {
        lua_pushstring(L, "");
        return 1;
    }
    char nameBuf[128] = {0};
    sdk_get_actor_name(ptr, nameBuf, (int)sizeof(nameBuf));
    lua_pushstring(L, nameBuf[0] ? nameBuf : "PLAYER");
    return 1;
}

static int actor_get_player_state(lua_State* L) {
    void* ptr = get_obj_ptr(L, 1);
    push_actor(L, ptr ? sdk_get_player_state(ptr) : NULL);
    return 1;
}

static int actor_get_ctrl_rot(lua_State* L) {
    void* pawn = NULL;
    if (luaL_testudata(L, 1, MT_PC)) {
        pawn = sdk_get_local_pawn();
    } else {
        pawn = get_obj_ptr(L, 1);
    }
    float rot[3] = {0.0f, 0.0f, 0.0f};
    if (pawn) {
        sdk_get_control_rotation(pawn, rot);
    }
    push_rot_table(L, rot[0], rot[1], rot[2]);
    return 1;
}

static int actor_set_ctrl_rot(lua_State* L) {
    void* pawn = NULL;
    if (luaL_testudata(L, 1, MT_PC)) {
        pawn = sdk_get_local_pawn();
    } else {
        pawn = get_obj_ptr(L, 1);
    }
    if (!pawn) return 0;

    float pitch = 0.0f, yaw = 0.0f, roll = 0.0f;
    if (lua_istable(L, 2) || lua_isuserdata(L, 2)) {
        lua_getfield(L, 2, "Pitch"); pitch = (float)lua_tonumber(L, -1); lua_pop(L, 1);
        lua_getfield(L, 2, "Yaw");   yaw   = (float)lua_tonumber(L, -1); lua_pop(L, 1);
        lua_getfield(L, 2, "Roll");  roll  = (float)lua_tonumber(L, -1); lua_pop(L, 1);
    } else if (lua_isnumber(L, 2)) {
        pitch = (float)lua_tonumber(L, 2);
        yaw   = (float)luaL_optnumber(L, 3, 0.0);
        roll  = (float)luaL_optnumber(L, 4, 0.0);
    } else {
        return 0;
    }

    if (isfinite(pitch) && isfinite(yaw) && isfinite(roll)) {
        sdk_set_control_rotation(pawn, pitch, yaw, roll);
    }
    return 0;
}

static int pc_get_pawn(lua_State* L) {
    (void)L;
    push_actor(L, sdk_get_local_pawn());
    return 1;
}

// ══════════════════════════════════════════════════════════════════
// slua / CGame / GameplayData Bindings
// ══════════════════════════════════════════════════════════════════
static int l_stub_false(lua_State* L) {
    lua_pushboolean(L, 0);
    return 1;
}

static int l_noop(lua_State* L) {
    (void)L;
    return 0;
}

static int l_nyx_log_lua(lua_State* L) {
    const char* msg = luaL_optstring(L, 1, "");
    NyxLog("[Lua] %s", msg);
    return 0;
}

static int check_obj_valid(lua_State* L, int idx) {
    if (lua_isnoneornil(L, idx)) return 0;

    ActorUD* ud = (ActorUD*)luaL_testudata(L, idx, MT_ACTOR);
    if (ud) return ud->ptr != NULL && sdk_is_alive(ud->ptr);

    ud = (ActorUD*)luaL_testudata(L, idx, MT_PC);
    if (ud) return ud->ptr != NULL;

    if (lua_islightuserdata(L, idx)) {
        return lua_touserdata(L, idx) != NULL;
    }
    if (lua_isuserdata(L, idx)) {
        return lua_touserdata(L, idx) != NULL;
    }
    return lua_toboolean(L, idx);
}

static int pick_arg_index(lua_State* L) {
    return (lua_gettop(L) >= 2 && lua_istable(L, 1)) ? 2 : 1;
}

static int l_slua_isvalid(lua_State* L) {
    int idx = pick_arg_index(L);
    lua_pushboolean(L, check_obj_valid(L, idx));
    return 1;
}

static int l_slua_loadobject(lua_State* L) {
    int idx = pick_arg_index(L);
    (void)luaL_optstring(L, idx, "");
    lua_newtable(L);
    return 1;
}

static int l_slua_array(lua_State* L) {
    (void)L;
    lua_newtable(L);
    return 1;
}

static int l_import(lua_State* L) {
    (void)luaL_optstring(L, 1, "");
    lua_newtable(L);
    lua_pushcfunction(L, l_stub_false);
    lua_setfield(L, -2, "IsDedicatedServer");
    return 1;
}

static int l_game_isvalid(lua_State* L) {
    int idx = pick_arg_index(L);
    lua_pushboolean(L, check_obj_valid(L, idx));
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
    void* pc = sdk_get_local_controller();
    push_pc(L, pc);
    return 1;
}

static int l_get_world(lua_State* L) {
    push_actor(L, sdk_get_world());
    return 1;
}

// ══════════════════════════════════════════════════════════════════
// GameLua Runtime Helpers (class, time_ticker, GamePlayTools, etc.)
// ══════════════════════════════════════════════════════════════════
static const char* k_lua_shims =
    "local function make_class(classname, super)\n"
    "  local cls = {}\n"
    "  if type(classname) == 'table' and super == nil then\n"
    "    super = classname\n"
    "    classname = 'AnonymousClass'\n"
    "  end\n"
    "  cls.__cname = tostring(classname or 'Class')\n"
    "  cls.__index = cls\n"
    "  if type(super) == 'table' then\n"
    "    cls.super = super\n"
    "    setmetatable(cls, { __index = super, __call = function(c, ...) return c.New(...) end })\n"
    "  else\n"
    "    setmetatable(cls, { __call = function(c, ...) return c.New(...) end })\n"
    "  end\n"
    "  function cls.New(...)\n"
    "    local obj = setmetatable({}, cls)\n"
    "    if type(obj.ctor) == 'function' then obj:ctor(...)\n"
    "    elseif type(obj.Initialize) == 'function' then obj:Initialize(...) end\n"
    "    return obj\n"
    "  end\n"
    "  cls.new = cls.New\n"
    "  return cls\n"
    "end\n"
    "_G.class = setmetatable({ New = make_class, new = make_class }, {\n"
    "  __call = function(_, ...) return make_class(...) end\n"
    "})\n"
    "\n"
    "local noop\n"
    "noop = setmetatable({}, { __call = function() return nil end, __index = function() return noop end })\n"
    "local function make_safe_module()\n"
    "  return setmetatable({}, {\n"
    "    __index = function(t, k)\n"
    "      local fn = setmetatable({}, { __call = function() return nil end, __index = function() return noop end })\n"
    "      rawset(t, k, fn)\n"
    "      return fn\n"
    "    end\n"
    "  })\n"
    "end\n"
    "_G.__nyx_make_safe_module = make_safe_module\n"
    "\n"
    "local tickers = {}\n"
    "local next_tk_id = 1\n"
    "local function add_tk(a, b, c, ...)\n"
    "  if a == _G.time_ticker then return add_tk(b, c, ...) end\n"
    "  local interval, fn, args\n"
    "  if type(a) == 'function' then\n"
    "    interval = 0.05; fn = a; args = { b, c, ... }\n"
    "  else\n"
    "    interval = tonumber(a) or 0.05; fn = b; args = { c, ... }\n"
    "  end\n"
    "  if type(fn) ~= 'function' then return 0 end\n"
    "  local id = next_tk_id; next_tk_id = next_tk_id + 1\n"
    "  tickers[id] = { fn = fn, interval = interval, elapsed = 0, args = args }\n"
    "  return id\n"
    "end\n"
    "local function del_tk(a, b)\n"
    "  local id = (a == _G.time_ticker) and b or a\n"
    "  if id then tickers[id] = nil end\n"
    "end\n"
    "_G.time_ticker = setmetatable({\n"
    "  add_ticker = add_tk, AddTicker = add_tk, add = add_tk, register = add_tk, set_interval = add_tk,\n"
    "  del_ticker = del_tk, DelTicker = del_tk, remove = del_tk, remove_ticker = del_tk, unregister = del_tk,\n"
    "  clear = function() tickers = {} end\n"
    "}, { __index = function() return add_tk end })\n"
    "_G.__nyx_run_tickers = function()\n"
    "  for _, tk in pairs(tickers) do\n"
    "    tk.elapsed = tk.elapsed + 0.10\n"
    "    if tk.elapsed >= tk.interval then\n"
    "      tk.elapsed = 0\n"
    "      local ok, err = pcall(tk.fn, table.unpack(tk.args))\n"
    "      if not ok and _G.__nyx_log then _G.__nyx_log('ticker err: ' .. tostring(err)) end\n"
    "    end\n"
    "  end\n"
    "end\n"
    "\n"
    "_G.CharacterBase = make_class('CharacterBase')\n"
    "_G.GamePlayTools = setmetatable({\n"
    "  GetLocalPlayerController = function() return GameplayData.GetPlayerController() end,\n"
    "  GetPlayerController = function() return GameplayData.GetPlayerController() end,\n"
    "  GetLocalCharacter = function() return GameplayData.GetLocalCharacter() end,\n"
    "  GetPlayerCharacter = function() return GameplayData.GetPlayerCharacter() end,\n"
    "  GetAllPlayerCharacters = function() return GameplayData.GetAllPlayerCharacters() end,\n"
    "  IsValid = function(o) return slua.isValid(o) end\n"
    "}, getmetatable(make_safe_module()))\n"
    "_G.MatchModeIdsConfig = make_safe_module()\n"
    "_G.InGameMarkTools = make_safe_module()\n";

// ══════════════════════════════════════════════════════════════════
// Custom Lua 5.4 Module Searcher (resolves require("A.B.ModName"))
// ══════════════════════════════════════════════════════════════════
static int nyx_module_loader(lua_State* L) {
    lua_pushvalue(L, 2);
    return 1;
}

static int nyx_fallback_searcher(lua_State* L) {
    const char* modname = luaL_checkstring(L, 1);

    const char* dot   = strrchr(modname, '.');
    const char* slash = strrchr(modname, '/');
    const char* shortname = modname;
    if (dot && dot + 1 > shortname)     shortname = dot + 1;
    if (slash && slash + 1 > shortname) shortname = slash + 1;

    lua_getglobal(L, shortname);
    if (lua_isnil(L, -1)) {
        lua_pop(L, 1);
        NyxLog("[require] auto-stub: %s -> _G.%s", modname, shortname);

        lua_getglobal(L, "__nyx_make_safe_module");
        if (lua_isfunction(L, -1) && lua_pcall(L, 0, 1, 0) == LUA_OK) {
            lua_pushvalue(L, -1);
            lua_setglobal(L, shortname);
        } else {
            lua_pop(L, 1);
            lua_newtable(L);
            lua_pushvalue(L, -1);
            lua_setglobal(L, shortname);
        }
    }

    lua_pushcfunction(L, nyx_module_loader);
    lua_insert(L, -2);
    return 2;
}

static void register_module_searcher(lua_State* L) {
    lua_getglobal(L, "package");
    if (!lua_istable(L, -1)) {
        lua_pop(L, 1);
        return;
    }

    lua_getfield(L, -1, "searchers");
    if (lua_istable(L, -1)) {
        lua_Integer nextIdx = (lua_Integer)lua_rawlen(L, -1) + 1;
        lua_pushcfunction(L, nyx_fallback_searcher);
        lua_rawseti(L, -2, nextIdx);
    }
    lua_pop(L, 2);
}

// ══════════════════════════════════════════════════════════════════
// Registration
// ══════════════════════════════════════════════════════════════════
static void register_actor_mt(lua_State* L) {
    luaL_newmetatable(L, MT_ACTOR);

    lua_pushcfunction(L, obj_eq);       lua_setfield(L, -2, "__eq");
    lua_pushcfunction(L, obj_tostring); lua_setfield(L, -2, "__tostring");

    lua_newtable(L);
    lua_pushcfunction(L, actor_get_team);         lua_setfield(L, -2, "GetTeamID");
    lua_pushcfunction(L, actor_is_alive);         lua_setfield(L, -2, "IsAlive");
    lua_pushcfunction(L, actor_is_dead);          lua_setfield(L, -2, "IsDead");
    lua_pushcfunction(L, actor_is_alive);         lua_setfield(L, -2, "IsValid");
    lua_pushcfunction(L, actor_get_loc);          lua_setfield(L, -2, "K2_GetActorLocation");
    lua_pushcfunction(L, actor_get_loc);          lua_setfield(L, -2, "GetActorLocation");
    lua_pushcfunction(L, actor_distance);         lua_setfield(L, -2, "GetDistanceTo");
    lua_pushcfunction(L, actor_get_name);         lua_setfield(L, -2, "GetPlayerNameSafety");
    lua_pushcfunction(L, actor_get_name);         lua_setfield(L, -2, "GetPlayerName");
    lua_pushcfunction(L, actor_get_player_state); lua_setfield(L, -2, "GetPlayerState");
    lua_pushcfunction(L, actor_get_ctrl_rot);     lua_setfield(L, -2, "GetControlRotation");
    lua_pushcfunction(L, actor_set_ctrl_rot);     lua_setfield(L, -2, "SetControlRotation");
    lua_setfield(L, -2, "__index");

    lua_pop(L, 1);
}

static void register_pc_mt(lua_State* L) {
    luaL_newmetatable(L, MT_PC);

    lua_pushcfunction(L, obj_eq);       lua_setfield(L, -2, "__eq");
    lua_pushcfunction(L, obj_tostring); lua_setfield(L, -2, "__tostring");

    lua_newtable(L);
    lua_pushcfunction(L, actor_get_ctrl_rot); lua_setfield(L, -2, "GetControlRotation");
    lua_pushcfunction(L, actor_set_ctrl_rot); lua_setfield(L, -2, "SetControlRotation");
    lua_pushcfunction(L, pc_get_pawn);        lua_setfield(L, -2, "K2_GetPawn");
    lua_pushcfunction(L, pc_get_pawn);        lua_setfield(L, -2, "GetControlledPawn");
    lua_pushcfunction(L, actor_get_loc);      lua_setfield(L, -2, "K2_GetActorLocation");
    lua_pushcfunction(L, actor_get_loc);      lua_setfield(L, -2, "GetActorLocation");
    lua_pushcfunction(L, actor_is_alive);     lua_setfield(L, -2, "IsValid");
    lua_setfield(L, -2, "__index");

    lua_pop(L, 1);
}

void bindings_register(lua_State* L) {
    register_actor_mt(L);
    register_pc_mt(L);

    lua_pushcfunction(L, l_nyx_log_lua);
    lua_setglobal(L, "__nyx_log");

    lua_newtable(L);
    lua_pushcfunction(L, l_slua_isvalid);    lua_setfield(L, -2, "isValid");
    lua_pushcfunction(L, l_slua_loadobject); lua_setfield(L, -2, "loadObject");
    lua_pushcfunction(L, l_slua_array);      lua_setfield(L, -2, "Array");
    lua_setglobal(L, "slua");

    lua_newtable(L);
    lua_pushcfunction(L, l_gpd_pc);    lua_setfield(L, -2, "GetPlayerController");
    lua_pushcfunction(L, l_get_world); lua_setfield(L, -2, "GetWorld");
    lua_setglobal(L, "slua_GameFrontendHUD");

    lua_register(L, "import", l_import);

    lua_newtable(L);
    lua_pushcfunction(L, l_game_isvalid); lua_setfield(L, -2, "IsValid");
    lua_pushcfunction(L, l_stub_false);   lua_setfield(L, -2, "IsClassOf");
    lua_pushcfunction(L, l_game_get_all); lua_setfield(L, -2, "GetAllPlayerPawns");
    lua_setglobal(L, "CGame");

    lua_newtable(L);
    lua_pushcfunction(L, l_game_isvalid); lua_setfield(L, -2, "IsValid");
    lua_pushcfunction(L, l_stub_false);   lua_setfield(L, -2, "IsClassOf");
    lua_pushcfunction(L, l_game_get_all); lua_setfield(L, -2, "GetAllPlayerPawns");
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

    if (luaL_dostring(L, k_lua_shims) != LUA_OK) {
        const char* err = lua_tostring(L, -1);
        NyxLog("shims error: %s", err ? err : "?");
        lua_pop(L, 1);
    }

    register_module_searcher(L);
}
