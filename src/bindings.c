// src/bindings.c — Complete Lua 5.4 <-> SDK & UIKit UMG Canvas Bridge (60Hz + Exact Pivot)
#include "lua.h"
#include "lauxlib.h"
#include "lualib.h"
#include "types.h"
#include "widgets.h"
#include "nyxlog.h"
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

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
    int    sdk_get_camera_pov(float locOut[3], float rotOut[3], float* fovOut);
    int    sdk_world_to_screen(const float world[3], float screenOut[2]);
    void   sdk_get_screen_size(float* outW, float* outH);
    void   sdk_get_actor_name(void* actor, char* outBuf, int bufSize);
    void   sdk_get_control_rotation(void* pawn, float out[3]);
    void   sdk_set_control_rotation(void* pawn, float pitch, float yaw, float roll);
    void*  sdk_get_player_state(void* pawn);
    int    sdk_is_alive(void* pawn);

    void   ui_create_view_for_widget(Widget* w);
    void   ui_update_widget(Widget* w);
    void   ui_destroy_widget(Widget* w);
#ifdef __cplusplus
}
#endif

#define MT_ACTOR "Actor"
#define MT_PC    "PlayerController"

typedef struct {
    void* ptr;
} ActorUD;

static void* get_obj_ptr(lua_State* L, int idx) {
    ActorUD* ud = (ActorUD*)luaL_testudata(L, idx, MT_ACTOR);
    if (ud) return ud->ptr;
    ud = (ActorUD*)luaL_testudata(L, idx, MT_PC);
    if (ud) return ud->ptr;
    if (lua_islightuserdata(L, idx)) return lua_touserdata(L, idx);
    return NULL;
}

static void push_actor(lua_State* L, void* obj) {
    if (!obj) { lua_pushnil(L); return; }
    ActorUD* ud = (ActorUD*)lua_newuserdata(L, sizeof(ActorUD));
    ud->ptr = obj;
    luaL_getmetatable(L, MT_ACTOR);
    lua_setmetatable(L, -2);
}

static void push_pc(lua_State* L, void* obj) {
    if (!obj) { lua_pushnil(L); return; }
    ActorUD* ud = (ActorUD*)lua_newuserdata(L, sizeof(ActorUD));
    ud->ptr = obj;
    luaL_getmetatable(L, MT_PC);
    lua_setmetatable(L, -2);
}

static void push_vec2_table(lua_State* L, float x, float y) {
    lua_createtable(L, 0, 2);
    lua_pushnumber(L, (lua_Number)x); lua_setfield(L, -2, "X");
    lua_pushnumber(L, (lua_Number)y); lua_setfield(L, -2, "Y");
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

static int read_vec3_arg(lua_State* L, int idx, float out[3]) {
    if (!lua_istable(L, idx) && !lua_isuserdata(L, idx)) return 0;
    lua_getfield(L, idx, "X"); out[0] = (float)lua_tonumber(L, -1); lua_pop(L, 1);
    lua_getfield(L, idx, "Y"); out[1] = (float)lua_tonumber(L, -1); lua_pop(L, 1);
    lua_getfield(L, idx, "Z"); out[2] = (float)lua_tonumber(L, -1); lua_pop(L, 1);
    return isfinite(out[0]) && isfinite(out[1]) && isfinite(out[2]);
}

// ══════════════════════════════════════════════════════════════════
// Native UMG Bridge
// ══════════════════════════════════════════════════════════════════
static int l_native_widget_new(lua_State* L) {
    const char* clsPath = luaL_optstring(L, 1, "");
    Widget* w = (Widget*)calloc(1, sizeof(Widget));
    if (!w) {
        lua_pushnil(L);
        return 1;
    }

    if (strstr(clsPath, "CanvasPanel")) {
        w->type = W_CANVAS;
        w->a = 0.0f; // CanvasPanel is an invisible layout container (prevents white box!)
    } else if (strstr(clsPath, "TextBlock")) {
        w->type = W_TEXTTBLOCK;
        w->r = 1.0f; w->g = 1.0f; w->b = 1.0f; w->a = 1.0f;
        w->w = 220.0f; w->h = 22.0f;
    } else if (strstr(clsPath, "Image")) {
        w->type = W_IMAGE;
        w->r = 1.0f; w->g = 1.0f; w->b = 1.0f; w->a = 0.0f;
    } else {
        w->type = W_BORDER;
        w->r = 1.0f; w->g = 1.0f; w->b = 1.0f; w->a = 1.0f;
    }

    w->visible = 1;
    w->text[0] = '\0';

    ui_create_view_for_widget(w);
    lua_pushlightuserdata(L, w);
    return 1;
}

static int l_native_widget_sync(lua_State* L) {
    Widget* w = (Widget*)lua_touserdata(L, 1);
    if (!w) return 0;

    float nx     = (float)luaL_optnumber(L, 2, 0.0);
    float ny     = (float)luaL_optnumber(L, 3, 0.0);
    float nw     = (float)luaL_optnumber(L, 4, 0.0);
    float nh     = (float)luaL_optnumber(L, 5, 0.0);
    float nr     = (float)luaL_optnumber(L, 6, 1.0);
    float ng     = (float)luaL_optnumber(L, 7, 1.0);
    float nb     = (float)luaL_optnumber(L, 8, 1.0);
    float na     = (float)luaL_optnumber(L, 9, 1.0);
    float nangle = (float)luaL_optnumber(L, 10, 0.0);
    int   nvis   = (int)luaL_optinteger(L, 11, 1);

    // Keep CanvasPanel and Image widgets transparent so they never draw white boxes
    if (w->type == W_CANVAS || w->type == W_IMAGE) {
        na = 0.0f;
    }

    // Ensure AutoSize TextBlocks always have a valid bounding box
    if (w->type == W_TEXTTBLOCK) {
        if (nw <= 1.0f) nw = 240.0f;
        if (nh <= 1.0f) nh = 24.0f;
    }

    int textChanged = 0;
    if (lua_isstring(L, 12)) {
        const char* txt = lua_tostring(L, 12);
        if (txt && strcmp(w->text, txt) != 0) {
            snprintf(w->text, sizeof(w->text), "%s", txt);
            textChanged = 1;
        }
    }

    // Skip redundant UIKit updates if nothing changed (keeps 60Hz silky smooth)
    if (!textChanged &&
        w->visible == nvis &&
        fabsf(w->x - nx) < 0.2f &&
        fabsf(w->y - ny) < 0.2f &&
        fabsf(w->w - nw) < 0.2f &&
        fabsf(w->h - nh) < 0.2f &&
        fabsf(w->angle - nangle) < 0.15f &&
        fabsf(w->r - nr) < 0.01f &&
        fabsf(w->g - ng) < 0.01f &&
        fabsf(w->b - nb) < 0.01f &&
        fabsf(w->a - na) < 0.01f) {
        return 0;
    }

    w->x       = nx;
    w->y       = ny;
    w->w       = nw;
    w->h       = nh;
    w->r       = nr;
    w->g       = ng;
    w->b       = nb;
    w->a       = na;
    w->angle   = nangle;
    w->visible = nvis;

    ui_update_widget(w);
    return 0;
}

static int l_native_widget_destroy(lua_State* L) {
    Widget* w = (Widget*)lua_touserdata(L, 1);
    if (!w) return 0;
    ui_destroy_widget(w);
    w->text[0] = '\0';
    free(w);
    return 0;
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
    void* local = sdk_get_local_pawn();
    if (!ptr) lua_pushinteger(L, -1);
    else if (ptr == local) lua_pushinteger(L, 1);
    else lua_pushinteger(L, 2);
    return 1;
}

static int actor_get_player_key(lua_State* L) {
    void* ptr = get_obj_ptr(L, 1);
    if (!ptr) { lua_pushnil(L); return 1; }
    lua_pushinteger(L, (lua_Integer)(uintptr_t)ptr);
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
    if (!ptr) { push_vec3_table(L, 0.0f, 0.0f, 0.0f); return 1; }
    float loc[3] = {0.0f, 0.0f, 0.0f};
    sdk_get_actor_location(ptr, loc);
    push_vec3_table(L, loc[0], loc[1], loc[2]);
    return 1;
}

static int actor_distance(lua_State* L) {
    void* a = get_obj_ptr(L, 1);
    void* b = get_obj_ptr(L, 2);
    if (!a || !b) { lua_pushnumber(L, 0.0); return 1; }
    float la[3] = {0.0f, 0.0f, 0.0f}, lb[3] = {0.0f, 0.0f, 0.0f};
    sdk_get_actor_location(a, la);
    sdk_get_actor_location(b, lb);
    float dx = la[0] - lb[0], dy = la[1] - lb[1], dz = la[2] - lb[2];
    lua_pushnumber(L, (lua_Number)sqrtf(dx * dx + dy * dy + dz * dz));
    return 1;
}

static int actor_get_name(lua_State* L) {
    void* ptr = get_obj_ptr(L, 1);
    if (!ptr) { lua_pushstring(L, ""); return 1; }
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
    void* pawn = luaL_testudata(L, 1, MT_PC) ? sdk_get_local_pawn() : get_obj_ptr(L, 1);
    float rot[3] = {0.0f, 0.0f, 0.0f};
    sdk_get_control_rotation(pawn, rot);
    push_rot_table(L, rot[0], rot[1], rot[2]);
    return 1;
}

static int actor_set_ctrl_rot(lua_State* L) {
    void* pawn = luaL_testudata(L, 1, MT_PC) ? sdk_get_local_pawn() : get_obj_ptr(L, 1);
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

static int pc_get_pawn(lua_State* L) { push_actor(L, sdk_get_local_pawn()); return 1; }
static int pc_get_local_pc(lua_State* L) { push_pc(L, sdk_get_local_controller()); return 1; }
static int pc_line_of_sight(lua_State* L) { (void)L; lua_pushboolean(L, 1); return 1; }

static int shared_project_w2s(lua_State* L, int worldIdx, int outIdx) {
    float world[3] = {0.0f, 0.0f, 0.0f};
    float scr[2]   = {0.0f, 0.0f};
    int ok = 0;

    if (read_vec3_arg(L, worldIdx, world)) {
        ok = sdk_world_to_screen(world, scr);
    }
    if (!ok) {
        scr[0] = 0.0f;
        scr[1] = 0.0f;
    }

    if (outIdx > 0 && (lua_istable(L, outIdx) || lua_isuserdata(L, outIdx))) {
        lua_pushnumber(L, (lua_Number)scr[0]); lua_setfield(L, outIdx, "X");
        lua_pushnumber(L, (lua_Number)scr[1]); lua_setfield(L, outIdx, "Y");
    }

    lua_pushboolean(L, ok);
    push_vec2_table(L, scr[0], scr[1]);
    return 2;
}

static int pc_project_w2s(lua_State* L) { return shared_project_w2s(L, 2, 3); }
static int gs_project_w2s(lua_State* L) {
    int worldIdx = (lua_istable(L, 1) && lua_gettop(L) >= 3) ? 3 : 2;
    return shared_project_w2s(L, worldIdx, worldIdx + 1);
}

static int pc_get_viewport_size(lua_State* L) {
    float w = 844.0f, h = 390.0f;
    sdk_get_screen_size(&w, &h);
    if (lua_gettop(L) >= 2 && (lua_istable(L, 2) || lua_isuserdata(L, 2))) {
        lua_pushnumber(L, (lua_Number)w); lua_setfield(L, 2, "X");
        lua_pushnumber(L, (lua_Number)h); lua_setfield(L, 2, "Y");
    }
    push_vec2_table(L, w, h);
    return 1;
}

static int l_get_viewport_size(lua_State* L) {
    float w = 844.0f, h = 390.0f;
    sdk_get_screen_size(&w, &h);
    push_vec2_table(L, w, h);
    return 1;
}

static int l_cam_get_loc(lua_State* L) {
    float loc[3] = {0.0f, 0.0f, 0.0f};
    sdk_get_camera_pov(loc, NULL, NULL);
    push_vec3_table(L, loc[0], loc[1], loc[2]);
    return 1;
}

static int l_cam_get_rot(lua_State* L) {
    float rot[3] = {0.0f, 0.0f, 0.0f};
    sdk_get_camera_pov(NULL, rot, NULL);
    push_rot_table(L, rot[0], rot[1], rot[2]);
    return 1;
}

static int l_gs_get_cam_mgr(lua_State* L) {
    lua_newtable(L);
    lua_pushcfunction(L, l_cam_get_loc); lua_setfield(L, -2, "GetCameraLocation");
    lua_pushcfunction(L, l_cam_get_rot); lua_setfield(L, -2, "GetCameraRotation");
    return 1;
}

// ══════════════════════════════════════════════════════════════════
// slua / CGame / GameplayData Bindings
// ══════════════════════════════════════════════════════════════════
static int l_stub_false(lua_State* L) { lua_pushboolean(L, 0); return 1; }
static int l_noop(lua_State* L) { (void)L; return 0; }

static int l_nyx_log_lua(lua_State* L) {
    const char* msg = luaL_optstring(L, 1, "");
    NyxLog("[Lua] %s", msg);
    return 0;
}

static int l_nyx_sdk_diag(lua_State* L) {
    void* w = sdk_get_world();
    void* pc = sdk_get_local_controller();
    void* pawn = sdk_get_local_pawn();
    void* arr[64];
    int n = sdk_get_all_players(arr, 64);
    float sw = 0, sh = 0;
    sdk_get_screen_size(&sw, &sh);
    NyxLog("[Diag] Screen=%.0fx%.0f World=%p PC=%p Pawn=%p Players=%d", sw, sh, w, pc, pawn, n);
    lua_pushinteger(L, n);
    return 1;
}

static int check_obj_valid(lua_State* L, int idx) {
    if (lua_isnoneornil(L, idx)) return 0;
    if (lua_istable(L, idx)) {
        lua_getfield(L, idx, "__nyx_destroyed");
        int dead = lua_toboolean(L, -1);
        lua_pop(L, 1);
        return !dead;
    }
    ActorUD* ud = (ActorUD*)luaL_testudata(L, idx, MT_ACTOR);
    if (ud) return ud->ptr != NULL && sdk_is_alive(ud->ptr);
    ud = (ActorUD*)luaL_testudata(L, idx, MT_PC);
    if (ud) return ud->ptr != NULL;
    if (lua_islightuserdata(L, idx)) return lua_touserdata(L, idx) != NULL;
    if (lua_isuserdata(L, idx)) return lua_touserdata(L, idx) != NULL;
    return lua_toboolean(L, idx);
}

static int pick_arg_index(lua_State* L) {
    return (lua_gettop(L) >= 2 && lua_istable(L, 1)) ? 2 : 1;
}

static int l_slua_isvalid(lua_State* L) {
    lua_pushboolean(L, check_obj_valid(L, pick_arg_index(L)));
    return 1;
}

static int l_slua_loadobject(lua_State* L) {
    (void)luaL_optstring(L, pick_arg_index(L), "");
    lua_newtable(L);
    return 1;
}

static int l_slua_array(lua_State* L) {
    (void)L;
    lua_newtable(L);
    return 1;
}

static int l_import(lua_State* L) {
    const char* cls = luaL_optstring(L, 1, "");
    if (strcmp(cls, "Vector2D") == 0 || strstr(cls, ".Vector2D")) { lua_getglobal(L, "FVector2D"); if (!lua_isnil(L, -1)) return 1; lua_pop(L, 1); }
    if (strcmp(cls, "Vector") == 0 || strstr(cls, ".Vector")) { lua_getglobal(L, "FVector"); if (!lua_isnil(L, -1)) return 1; lua_pop(L, 1); }
    if (strcmp(cls, "Rotator") == 0 || strstr(cls, ".Rotator")) { lua_getglobal(L, "FRotator"); if (!lua_isnil(L, -1)) return 1; lua_pop(L, 1); }
    if (strcmp(cls, "LinearColor") == 0 || strstr(cls, ".LinearColor")) { lua_getglobal(L, "FLinearColor"); if (!lua_isnil(L, -1)) return 1; lua_pop(L, 1); }
    if (strcmp(cls, "SlateColor") == 0 || strstr(cls, ".SlateColor")) { lua_getglobal(L, "FSlateColor"); if (!lua_isnil(L, -1)) return 1; lua_pop(L, 1); }
    if (strstr(cls, "GameplayStatics")) { lua_getglobal(L, "GameplayStatics"); if (lua_istable(L, -1)) return 1; lua_pop(L, 1); }
    if (strstr(cls, "WidgetLayoutLibrary")) { lua_getglobal(L, "WidgetLayoutLibrary"); if (lua_istable(L, -1)) return 1; lua_pop(L, 1); }
    if (strstr(cls, "KismetMathLibrary")) { lua_getglobal(L, "KismetMathLibrary"); if (lua_istable(L, -1)) return 1; lua_pop(L, 1); }

    lua_newtable(L);
    lua_pushcfunction(L, l_stub_false);
    lua_setfield(L, -2, "IsDedicatedServer");
    return 1;
}

static int l_game_isvalid(lua_State* L) { lua_pushboolean(L, check_obj_valid(L, pick_arg_index(L))); return 1; }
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
static int l_gpd_local_char(lua_State* L) { push_actor(L, sdk_get_local_pawn()); return 1; }
static int l_gpd_all_chars(lua_State* L) { return l_game_get_all(L); }
static int l_gpd_pc(lua_State* L) { push_pc(L, sdk_get_local_controller()); return 1; }
static int l_get_world(lua_State* L) { push_actor(L, sdk_get_world()); return 1; }

// ══════════════════════════════════════════════════════════════════
// GameLua Runtime + UMG Pivot-Compensated UIKit Bridge
// ══════════════════════════════════════════════════════════════════
static const char* k_lua_shims =
    "_G.FSlateColor = function(c) return c end\n"
    "\n"
    "_G.KismetMathLibrary = {\n"
    "  FindLookAtRotation = function(s, t)\n"
    "    if not s or not t then return { Pitch = 0, Yaw = 0, Roll = 0 } end\n"
    "    local dx = (t.X or 0) - (s.X or 0)\n"
    "    local dy = (t.Y or 0) - (s.Y or 0)\n"
    "    local dz = (t.Z or 0) - (s.Z or 0)\n"
    "    local dist2d = math.sqrt(dx * dx + dy * dy)\n"
    "    local pitch = math.deg(math.atan(dz, dist2d))\n"
    "    local yaw = math.deg(math.atan(dy, dx))\n"
    "    return { Pitch = pitch, Yaw = yaw, Roll = 0 }\n"
    "  end\n"
    "}\n"
    "\n"
    "-- ─── UMG Widget & Slot Tree with UIKit Center-Pivot Compensation ───\n"
    "local function update_widget_tree(w)\n"
    "  if not w or w.__nyx_destroyed then return end\n"
    "  local width  = w._w or 0\n"
    "  local height = w._h or 0\n"
    "  local angle  = w._angle or 0\n"
    "  local absX   = (w._parentX or 0) + (w._x or 0) - width * (w._alignX or 0)\n"
    "  local absY   = (w._parentY or 0) + (w._y or 0) - height * (w._alignY or 0)\n"
    "  local vis    = ((w._parentVis == nil or w._parentVis == 1) and (w._vis == 1)) and 1 or 0\n"
    "\n"
    "  -- UMG rotates lines around RenderTransformPivot=(0.0, 0.5), whereas UIView rotates around (0.5, 0.5).\n"
    "  -- Shift frame origin so the rotated line starts at the exact left-center anchor point.\n"
    "  if angle ~= 0 and width > 0 then\n"
    "    local rad = angle * 0.017453292519943295\n"
    "    local halfW = width * 0.5\n"
    "    absX = absX + halfW * (math.cos(rad) - 1.0)\n"
    "    absY = absY + halfW * math.sin(rad)\n"
    "  end\n"
    "\n"
    "  if w._ptr then\n"
    "    __nyx_widget_sync(w._ptr, absX, absY, width, height, w._r or 1, w._g or 1, w._b or 1, w._a or 1, angle, vis, w._text)\n"
    "  end\n"
    "  if w._children then\n"
    "    for _, ch in ipairs(w._children) do\n"
    "      ch._parentX = (w._parentX or 0) + (w._x or 0) - width * (w._alignX or 0)\n"
    "      ch._parentY = (w._parentY or 0) + (w._y or 0) - height * (w._alignY or 0)\n"
    "      ch._parentVis = vis\n"
    "      update_widget_tree(ch)\n"
    "    end\n"
    "  end\n"
    "end\n"
    "\n"
    "local SlotMT = {}\n"
    "SlotMT.__index = SlotMT\n"
    "function SlotMT:SetPosition(v)\n"
    "  if v then self._w._x = v.X or 0; self._w._y = v.Y or 0 end\n"
    "  update_widget_tree(self._w)\n"
    "end\n"
    "function SlotMT:SetSize(v)\n"
    "  if v then self._w._w = v.X or 0; self._w._h = v.Y or 0 end\n"
    "  update_widget_tree(self._w)\n"
    "end\n"
    "function SlotMT:SetAlignment(v)\n"
    "  if v then self._w._alignX = v.X or 0; self._w._alignY = v.Y or 0 end\n"
    "  update_widget_tree(self._w)\n"
    "end\n"
    "function SlotMT:SetAutoSize(b)\n"
    "  self._w._autoSize = b\n"
    "  if b and self._w._isText then\n"
    "    if (self._w._w or 0) <= 1 then self._w._w = 240 end\n"
    "    if (self._w._h or 0) <= 1 then self._w._h = 24 end\n"
    "    update_widget_tree(self._w)\n"
    "  end\n"
    "end\n"
    "function SlotMT:SetZOrder(z) self._w._z = z end\n"
    "\n"
    "local WidgetMT = {}\n"
    "WidgetMT.__index = function(t, k)\n"
    "  if k == 'Font' then\n"
    "    local f = rawget(t, '_font') or { Size = 12 }\n"
    "    rawset(t, '_font', f)\n"
    "    return f\n"
    "  end\n"
    "  return WidgetMT[k]\n"
    "end\n"
    "function WidgetMT:SetBrushColor(c)\n"
    "  if c and not self._isCanvas then\n"
    "    self._r = c.R or 1; self._g = c.G or 1; self._b = c.B or 1; self._a = c.A or 1\n"
    "  end\n"
    "  update_widget_tree(self)\n"
    "end\n"
    "function WidgetMT:SetColorAndOpacity(c)\n"
    "  if type(c) == 'table' and c.SpecifiedColor then c = c.SpecifiedColor end\n"
    "  if c then\n"
    "    self._r = c.R or 1; self._g = c.G or 1; self._b = c.B or 1; self._a = c.A or 1\n"
    "  end\n"
    "  update_widget_tree(self)\n"
    "end\n"
    "function WidgetMT:SetText(txt)\n"
    "  self._text = tostring(txt or '')\n"
    "  update_widget_tree(self)\n"
    "end\n"
    "function WidgetMT:SetWidgetVisibility(v)\n"
    "  self._vis = (v == 1 or v == 2) and 0 or 1\n"
    "  update_widget_tree(self)\n"
    "end\n"
    "function WidgetMT:SetRenderAngle(ang)\n"
    "  self._angle = tonumber(ang) or 0\n"
    "  update_widget_tree(self)\n"
    "end\n"
    "function WidgetMT:AddChildToCanvas(child)\n"
    "  if not child then return nil end\n"
    "  self._children = self._children or {}\n"
    "  table.insert(self._children, child)\n"
    "  child._parent = self\n"
    "  child._parentX = (self._parentX or 0) + (self._x or 0) - (self._w or 0) * (self._alignX or 0)\n"
    "  child._parentY = (self._parentY or 0) + (self._y or 0) - (self._h or 0) * (self._alignY or 0)\n"
    "  child._parentVis = ((self._parentVis == nil or self._parentVis == 1) and (self._vis == 1)) and 1 or 0\n"
    "  local slot = setmetatable({ _w = child }, SlotMT)\n"
    "  child._slot = slot\n"
    "  update_widget_tree(child)\n"
    "  return slot\n"
    "end\n"
    "function WidgetMT:GetCachedGeometry() return nil end\n"
    "function WidgetMT:RemoveFromParent()\n"
    "  if self._parent and self._parent._children then\n"
    "    for i, ch in ipairs(self._parent._children) do\n"
    "      if ch == self then table.remove(self._parent._children, i) break end\n"
    "    end\n"
    "  end\n"
    "  self._vis = 0\n"
    "  update_widget_tree(self)\n"
    "end\n"
    "function WidgetMT:ConditionalBeginDestroy()\n"
    "  if self.__nyx_destroyed then return end\n"
    "  self.__nyx_destroyed = true\n"
    "  if self._children then\n"
    "    for _, ch in ipairs(self._children) do ch:ConditionalBeginDestroy() end\n"
    "  end\n"
    "  if self._ptr then\n"
    "    __nyx_widget_destroy(self._ptr)\n"
    "    self._ptr = nil\n"
    "  end\n"
    "end\n"
    "\n"
    "local function create_umg_widget(clsPath)\n"
    "  local isCanvas = tostring(clsPath or ''):find('CanvasPanel') ~= nil\n"
    "  local isText   = tostring(clsPath or ''):find('TextBlock') ~= nil\n"
    "  local ptr = __nyx_widget_new(clsPath or '')\n"
    "  return setmetatable({\n"
    "    _ptr = ptr, _isCanvas = isCanvas, _isText = isText,\n"
    "    _x = 0, _y = 0, _w = isText and 240 or 0, _h = isText and 24 or 0,\n"
    "    _alignX = 0, _alignY = 0,\n"
    "    _r = 1, _g = 1, _b = 1, _a = isCanvas and 0 or 1,\n"
    "    _angle = 0, _vis = 1, _text = '',\n"
    "    _parentX = 0, _parentY = 0, _parentVis = 1,\n"
    "    _children = {}\n"
    "  }, WidgetMT)\n"
    "end\n"
    "\n"
    "local root_canvas = create_umg_widget('/Script/UMG.CanvasPanel')\n"
    "local main_control_ui = { CanvasPanel_0 = root_canvas, CanvasPanel_42 = root_canvas }\n"
    "_G.InGameUITools = {\n"
    "  GetMainControlBaseUI = function() return main_control_ui end\n"
    "}\n"
    "\n"
    "-- ─── Class & Mixin Helpers ───\n"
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
    "_G.combine_class = setmetatable({\n"
    "  DeclareFeature = function(cls, features, name)\n"
    "    if type(cls) == 'table' then cls.__features = features; cls.__name = name end\n"
    "    return cls\n"
    "  end\n"
    "}, {\n"
    "  __call = function(_, target, ...)\n"
    "    if type(target) ~= 'table' then target = {} end\n"
    "    for i = 1, select('#', ...) do\n"
    "      local mixin = select(i, ...)\n"
    "      if type(mixin) == 'table' then\n"
    "        for k, v in pairs(mixin) do if target[k] == nil then target[k] = v end end\n"
    "      end\n"
    "    end\n"
    "    return target\n"
    "  end\n"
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
    "-- ─── Timers (60Hz step = 0.016s) ───\n"
    "local tickers = {}\n"
    "local next_tk_id = 1\n"
    "local function add_tk_internal(once, a, b, c, ...)\n"
    "  if a == _G.time_ticker or a == _G.timer then return add_tk_internal(once, b, c, ...) end\n"
    "  local interval, fn, args\n"
    "  if type(a) == 'function' then\n"
    "    interval = 0.016; fn = a; args = { b, c, ... }\n"
    "  else\n"
    "    interval = tonumber(a) or 0.016; fn = b; args = { c, ... }\n"
    "  end\n"
    "  if type(fn) ~= 'function' then return 0 end\n"
    "  local id = next_tk_id; next_tk_id = next_tk_id + 1\n"
    "  tickers[id] = { fn = fn, interval = interval, elapsed = 0, once = once, args = args }\n"
    "  return id\n"
    "end\n"
    "local function add_tk(...) return add_tk_internal(false, ...) end\n"
    "local function add_tk_once(...) return add_tk_internal(true, ...) end\n"
    "local function del_tk(a, b)\n"
    "  local id = (a == _G.time_ticker or a == _G.timer) and b or a\n"
    "  if id then tickers[id] = nil end\n"
    "end\n"
    "_G.time_ticker = setmetatable({\n"
    "  add_ticker = add_tk, AddTicker = add_tk, add = add_tk, register = add_tk,\n"
    "  AddTimerOnce = add_tk_once, add_timer_once = add_tk_once, SetGameTimer = add_tk_once,\n"
    "  del_ticker = del_tk, DelTicker = del_tk, remove = del_tk, remove_ticker = del_tk, unregister = del_tk,\n"
    "  clear = function() tickers = {} end\n"
    "}, { __index = function() return add_tk end })\n"
    "_G.timer = _G.time_ticker\n"
    "_G.__nyx_run_tickers = function()\n"
    "  local snapshot = {}\n"
    "  for id, tk in pairs(tickers) do snapshot[id] = tk end\n"
    "  for id, tk in pairs(snapshot) do\n"
    "    if tickers[id] then\n"
    "      tk.elapsed = tk.elapsed + 0.016\n"
    "      if tk.elapsed >= tk.interval then\n"
    "        if tk.once then tickers[id] = nil else tk.elapsed = 0 end\n"
    "        local ok, err = pcall(tk.fn, table.unpack(tk.args))\n"
    "        if not ok and _G.__nyx_log then _G.__nyx_log('ticker err: ' .. tostring(err)) end\n"
    "      end\n"
    "    end\n"
    "  end\n"
    "end\n"
    "\n"
    "_G.CharacterBase = make_class('CharacterBase')\n"
    "local shared_game_api = setmetatable({\n"
    "  GetLocalPlayerController = function() return GameplayData.GetPlayerController() end,\n"
    "  GetPlayerController = function() return GameplayData.GetPlayerController() end,\n"
    "  GetLocalCharacter = function() return GameplayData.GetLocalCharacter() end,\n"
    "  GetPlayerCharacter = function() return GameplayData.GetPlayerCharacter() end,\n"
    "  GetAllPlayerCharacters = function() return GameplayData.GetAllPlayerCharacters() end,\n"
    "  GetAllPlayerPawns = function() return GameplayData.GetAllPlayerCharacters() end,\n"
    "  IsValid = function(o) return slua.isValid(o) end\n"
    "}, getmetatable(make_safe_module()))\n"
    "_G.GamePlayTools = shared_game_api\n"
    "_G.CGameState = shared_game_api\n"
    "_G.MatchModeIdsConfig = make_safe_module()\n"
    "_G.InGameMarkTools = make_safe_module()\n"
    "_G.ui_util = {\n"
    "  GetViewportSize = function() return GameplayStatics.GetViewportSize() end,\n"
    "  GetItemBigIcon = function() return '' end\n"
    "}\n"
    "_G.CGame.NewObjectFromPath = function(_, path) return create_umg_widget(path) end\n";

// ══════════════════════════════════════════════════════════════════
// Custom Lua 5.4 Module Searcher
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
    if (!lua_istable(L, -1)) { lua_pop(L, 1); return; }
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
static int actor_index(lua_State* L) {
    const char* key = luaL_checkstring(L, 2);
    lua_getmetatable(L, 1);
    lua_getfield(L, -1, "_methods");
    lua_getfield(L, -1, key);
    if (!lua_isnil(L, -1)) return 1;
    lua_pop(L, 3);

    if (strcmp(key, "Health") == 0)          { lua_pushnumber(L, 100.0); return 1; }
    if (strcmp(key, "HealthMax") == 0)       { lua_pushnumber(L, 100.0); return 1; }
    if (strcmp(key, "PlayerKey") == 0)       { return actor_get_player_key(L); }
    if (strcmp(key, "PlayerState") == 0)     { return actor_get_player_state(L); }
    if (strcmp(key, "bIsWeaponFiring") == 0) { lua_pushboolean(L, 1); return 1; }
    if (strcmp(key, "bIsGunADS") == 0)       { lua_pushboolean(L, 0); return 1; }

    lua_pushnil(L);
    return 1;
}

static void register_actor_mt(lua_State* L) {
    luaL_newmetatable(L, MT_ACTOR);
    lua_pushcfunction(L, obj_eq);       lua_setfield(L, -2, "__eq");
    lua_pushcfunction(L, obj_tostring); lua_setfield(L, -2, "__tostring");
    lua_pushcfunction(L, actor_index);  lua_setfield(L, -2, "__index");

    lua_newtable(L);
    lua_pushcfunction(L, actor_get_team);         lua_setfield(L, -2, "GetTeamID");
    lua_pushcfunction(L, actor_get_player_key);   lua_setfield(L, -2, "GetPlayerKey");
    lua_pushcfunction(L, actor_is_alive);         lua_setfield(L, -2, "IsAlive");
    lua_pushcfunction(L, actor_is_dead);          lua_setfield(L, -2, "IsDead");
    lua_pushcfunction(L, actor_is_alive);         lua_setfield(L, -2, "IsValid");
    lua_pushcfunction(L, actor_get_loc);          lua_setfield(L, -2, "K2_GetActorLocation");
    lua_pushcfunction(L, actor_get_loc);          lua_setfield(L, -2, "GetActorLocation");
    lua_pushcfunction(L, actor_distance);         lua_setfield(L, -2, "GetDistanceTo");
    lua_pushcfunction(L, actor_get_name);         lua_setfield(L, -2, "GetPlayerNameSafety");
    lua_pushcfunction(L, actor_get_name);         lua_setfield(L, -2, "GetPlayerName");
    lua_pushcfunction(L, actor_get_player_state); lua_setfield(L, -2, "GetPlayerState");
    lua_pushcfunction(L, actor_get_player_state); lua_setfield(L, -2, "GetPlayerStateSafety");
    lua_pushcfunction(L, pc_get_local_pc);        lua_setfield(L, -2, "GetPlayerControllerSafety");
    lua_pushcfunction(L, pc_get_local_pc);        lua_setfield(L, -2, "GetControllerSafety");
    lua_pushcfunction(L, actor_get_ctrl_rot);     lua_setfield(L, -2, "GetControlRotation");
    lua_pushcfunction(L, actor_set_ctrl_rot);     lua_setfield(L, -2, "SetControlRotation");
    lua_setfield(L, -2, "_methods");
    lua_pop(L, 1);
}

static void register_pc_mt(lua_State* L) {
    luaL_newmetatable(L, MT_PC);
    lua_pushcfunction(L, obj_eq);       lua_setfield(L, -2, "__eq");
    lua_pushcfunction(L, obj_tostring); lua_setfield(L, -2, "__tostring");

    lua_newtable(L);
    lua_pushcfunction(L, actor_get_ctrl_rot);   lua_setfield(L, -2, "GetControlRotation");
    lua_pushcfunction(L, actor_set_ctrl_rot);   lua_setfield(L, -2, "SetControlRotation");
    lua_pushcfunction(L, pc_get_pawn);          lua_setfield(L, -2, "K2_GetPawn");
    lua_pushcfunction(L, pc_get_pawn);          lua_setfield(L, -2, "GetPawn");
    lua_pushcfunction(L, pc_get_pawn);          lua_setfield(L, -2, "GetControlledPawn");
    lua_pushcfunction(L, pc_get_pawn);          lua_setfield(L, -2, "GetPlayerCharacterSafety");
    lua_pushcfunction(L, pc_get_pawn);          lua_setfield(L, -2, "GetPlayerCharacter");
    lua_pushcfunction(L, actor_get_player_key); lua_setfield(L, -2, "GetPlayerKey");
    lua_pushcfunction(L, pc_project_w2s);       lua_setfield(L, -2, "ProjectWorldLocationToScreen");
    lua_pushcfunction(L, pc_get_viewport_size); lua_setfield(L, -2, "GetViewportSize");
    lua_pushcfunction(L, pc_line_of_sight);     lua_setfield(L, -2, "LineOfSightTo");
    lua_pushcfunction(L, actor_get_loc);        lua_setfield(L, -2, "K2_GetActorLocation");
    lua_pushcfunction(L, actor_get_loc);        lua_setfield(L, -2, "GetActorLocation");
    lua_pushcfunction(L, actor_is_alive);       lua_setfield(L, -2, "IsValid");
    lua_setfield(L, -2, "__index");
    lua_pop(L, 1);
}

void bindings_register(lua_State* L) {
    register_actor_mt(L);
    register_pc_mt(L);

    lua_pushcfunction(L, l_nyx_log_lua);          lua_setglobal(L, "__nyx_log");
    lua_pushcfunction(L, l_nyx_sdk_diag);         lua_setglobal(L, "__nyx_sdk_diag");
    lua_pushcfunction(L, l_native_widget_new);    lua_setglobal(L, "__nyx_widget_new");
    lua_pushcfunction(L, l_native_widget_sync);   lua_setglobal(L, "__nyx_widget_sync");
    lua_pushcfunction(L, l_native_widget_destroy);lua_setglobal(L, "__nyx_widget_destroy");

    lua_newtable(L);
    lua_pushcfunction(L, l_slua_isvalid);    lua_setfield(L, -2, "isValid");
    lua_pushcfunction(L, l_slua_loadobject); lua_setfield(L, -2, "loadObject");
    lua_pushcfunction(L, l_slua_array);      lua_setfield(L, -2, "Array");
    lua_setglobal(L, "slua");

    lua_newtable(L);
    lua_pushcfunction(L, l_gpd_pc);    lua_setfield(L, -2, "GetPlayerController");
    lua_pushcfunction(L, l_get_world); lua_setfield(L, -2, "GetWorld");
    lua_setglobal(L, "slua_GameFrontendHUD");

    lua_newtable(L);
    lua_pushcfunction(L, gs_project_w2s);      lua_setfield(L, -2, "ProjectWorldToScreen");
    lua_pushcfunction(L, l_get_viewport_size); lua_setfield(L, -2, "GetViewportSize");
    lua_pushcfunction(L, l_gs_get_cam_mgr);    lua_setfield(L, -2, "GetPlayerCameraManager");
    lua_pushcfunction(L, l_stub_false);        lua_setfield(L, -2, "IsDedicatedServer");
    lua_setglobal(L, "GameplayStatics");

    lua_newtable(L);
    lua_pushcfunction(L, gs_project_w2s);      lua_setfield(L, -2, "ProjectWorldLocationToWidgetPosition");
    lua_pushcfunction(L, l_get_viewport_size); lua_setfield(L, -2, "GetViewportSize");
    lua_setglobal(L, "WidgetLayoutLibrary");

    lua_register(L, "import", l_import);

    lua_newtable(L);
    lua_pushcfunction(L, l_game_isvalid); lua_setfield(L, -2, "IsValid");
    lua_pushcfunction(L, l_stub_false);   lua_setfield(L, -2, "IsClassOf");
    lua_pushcfunction(L, l_stub_false);   lua_setfield(L, -2, "IsAI");
    lua_pushcfunction(L, l_game_get_all); lua_setfield(L, -2, "GetAllPlayerPawns");
    lua_setglobal(L, "CGame");

    lua_newtable(L);
    lua_pushcfunction(L, l_game_isvalid); lua_setfield(L, -2, "IsValid");
    lua_pushcfunction(L, l_stub_false);   lua_setfield(L, -2, "IsClassOf");
    lua_pushcfunction(L, l_stub_false);   lua_setfield(L, -2, "IsAI");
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
