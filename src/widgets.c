// src/widgets.c — Crash-safe Lua 5.4 UMG widget bridge
#include "lua.h"
#include "lauxlib.h"
#include "lualib.h"
#include "widgets.h"
#include <math.h>
#include <stdlib.h>
#include <string.h>

extern void ui_create_view_for_widget(Widget* w);
extern void ui_update_widget(Widget* w);
extern void ui_destroy_widget(Widget* w);

#define MT_WIDGET "Widget"

// ══════════════════════════════════════════════════════════════════
// Helpers
// ══════════════════════════════════════════════════════════════════
static inline int is_table_or_ud(lua_State* L, int idx) {
    return lua_istable(L, idx) || lua_isuserdata(L, idx);
}

static float read_num_field(lua_State* L, int idx, const char* k1, const char* k2, float defVal) {
    float res = defVal;
    lua_getfield(L, idx, k1);
    if (lua_isnumber(L, -1)) {
        res = (float)lua_tonumber(L, -1);
        lua_pop(L, 1);
        return isfinite(res) ? res : defVal;
    }
    lua_pop(L, 1);

    if (k2) {
        lua_getfield(L, idx, k2);
        if (lua_isnumber(L, -1)) {
            res = (float)lua_tonumber(L, -1);
            lua_pop(L, 1);
            return isfinite(res) ? res : defVal;
        }
        lua_pop(L, 1);
    }
    return defVal;
}

static void read_rgba(lua_State* L, int idx, Widget* w) {
    if (is_table_or_ud(L, idx)) {
        // Support FSlateColor { SpecifiedColor = { R, G, B, A } } as well as FLinearColor { R, G, B, A }
        lua_getfield(L, idx, "SpecifiedColor");
        int targetIdx = idx;
        int popped = 0;
        if (is_table_or_ud(L, -1)) {
            targetIdx = lua_absindex(L, -1);
            popped = 1;
        } else {
            lua_pop(L, 1);
        }

        w->r = read_num_field(L, targetIdx, "R", "r", w->r);
        w->g = read_num_field(L, targetIdx, "G", "g", w->g);
        w->b = read_num_field(L, targetIdx, "B", "b", w->b);
        w->a = read_num_field(L, targetIdx, "A", "a", 1.0f);

        if (popped) lua_pop(L, 1);
    } else if (lua_isnumber(L, idx)) {
        w->r = (float)lua_tonumber(L, idx);
        w->g = (float)luaL_optnumber(L, idx + 1, 1.0);
        w->b = (float)luaL_optnumber(L, idx + 2, 1.0);
        w->a = (float)luaL_optnumber(L, idx + 3, 1.0);
    }
}

static int widget_gc(lua_State* L) {
    Widget** pw = (Widget**)luaL_testudata(L, 1, MT_WIDGET);
    if (pw && *pw) {
        ui_destroy_widget(*pw);
        free(*pw);
        *pw = NULL;
    }
    return 0;
}

static Widget* new_widget(lua_State* L, WidgetType type) {
    Widget* w = (Widget*)calloc(1, sizeof(Widget));
    if (!w) {
        lua_pushnil(L);
        return NULL;
    }

    Widget** pw = (Widget**)lua_newuserdata(L, sizeof(Widget*));
    *pw = w;
    w->type    = type;
    w->visible = 1;
    w->zorder  = 0;
    w->r = w->g = w->b = w->a = 1.0f;

    luaL_getmetatable(L, MT_WIDGET);
    lua_setmetatable(L, -2);
    return w;
}

Widget* widgets_get(lua_State* L, int idx) {
    Widget** pw = (Widget**)luaL_testudata(L, idx, MT_WIDGET);
    return (pw && *pw) ? *pw : NULL;
}

// ══════════════════════════════════════════════════════════════════
// Constructors
// ══════════════════════════════════════════════════════════════════
static int w_canvas_new(lua_State* L) {
    new_widget(L, W_CANVAS);
    return 1;
}
static int w_border_new(lua_State* L) {
    new_widget(L, W_BORDER);
    return 1;
}
static int w_textblock_new(lua_State* L) {
    new_widget(L, W_TEXTTBLOCK);
    return 1;
}
static int w_image_new(lua_State* L) {
    new_widget(L, W_IMAGE);
    return 1;
}

// ══════════════════════════════════════════════════════════════════
// Methods
// ══════════════════════════════════════════════════════════════════
static int w_set_brush_color(lua_State* L) {
    Widget* w = widgets_get(L, 1);
    if (!w) return 0;
    read_rgba(L, 2, w);
    ui_update_widget(w);
    return 0;
}

static int w_set_color_and_opacity(lua_State* L) {
    Widget* w = widgets_get(L, 1);
    if (!w) return 0;
    read_rgba(L, 2, w);
    ui_update_widget(w);
    return 0;
}

static int w_set_visibility(lua_State* L) {
    Widget* w = widgets_get(L, 1);
    if (!w) return 0;

    if (lua_isboolean(L, 2)) {
        w->visible = lua_toboolean(L, 2) ? 1 : 0;
    } else if (lua_isinteger(L, 2) || lua_isnumber(L, 2)) {
        int vis = (int)lua_tointeger(L, 2);
        // UEnums.ESlateVisibility: Visible=0, Collapsed=1, HitTestInvisible=2, SelfHitTestInvisible=3
        w->visible = (vis != 1) ? 1 : 0;
    } else {
        return 0;
    }

    ui_update_widget(w);
    return 0;
}

static int w_set_text(lua_State* L) {
    Widget* w = widgets_get(L, 1);
    if (!w) return 0;

    if (lua_isnoneornil(L, 2)) {
        w->text[0] = '\0';
    } else {
        size_t len = 0;
        const char* t = luaL_tolstring(L, 2, &len);
        if (t) {
            size_t copyLen = len < (sizeof(w->text) - 1) ? len : (sizeof(w->text) - 1);
            memcpy(w->text, t, copyLen);
            w->text[copyLen] = '\0';
        }
        lua_pop(L, 1); // pop string pushed by luaL_tolstring
    }

    ui_update_widget(w);
    return 0;
}

static int w_set_position(lua_State* L) {
    Widget* w = widgets_get(L, 1);
    if (!w) return 0;

    if (is_table_or_ud(L, 2)) {
        w->x = read_num_field(L, 2, "X", "x", w->x);
        w->y = read_num_field(L, 2, "Y", "y", w->y);
    } else if (lua_isnumber(L, 2) && lua_isnumber(L, 3)) {
        w->x = (float)lua_tonumber(L, 2);
        w->y = (float)lua_tonumber(L, 3);
    }
    ui_update_widget(w);
    return 0;
}

static int w_set_size(lua_State* L) {
    Widget* w = widgets_get(L, 1);
    if (!w) return 0;

    if (is_table_or_ud(L, 2)) {
        w->w = read_num_field(L, 2, "X", "x", w->w);
        w->h = read_num_field(L, 2, "Y", "y", w->h);
    } else if (lua_isnumber(L, 2) && lua_isnumber(L, 3)) {
        w->w = (float)lua_tonumber(L, 2);
        w->h = (float)lua_tonumber(L, 3);
    }
    ui_update_widget(w);
    return 0;
}

static int w_set_render_angle(lua_State* L) {
    Widget* w = widgets_get(L, 1);
    if (!w || !lua_isnumber(L, 2)) return 0;
    float ang = (float)lua_tonumber(L, 2);
    w->angle = isfinite(ang) ? ang : 0.0f;
    ui_update_widget(w);
    return 0;
}

static int w_set_zorder(lua_State* L) {
    Widget* w = widgets_get(L, 1);
    if (!w || !lua_isnumber(L, 2)) return 0;
    w->zorder = (int)lua_tointeger(L, 2);
    ui_update_widget(w);
    return 0;
}

static int w_add_child(lua_State* L) {
    Widget* parent = widgets_get(L, 1);
    Widget* child  = widgets_get(L, 2);
    if (parent && child) {
        child->parent = parent;
        child->visible = 1;
        ui_update_widget(child);
    }
    if (!lua_isnoneornil(L, 2)) {
        lua_pushvalue(L, 2);
    } else {
        lua_pushnil(L);
    }
    return 1;
}

static int w_remove_parent(lua_State* L) {
    Widget* w = widgets_get(L, 1);
    if (!w) return 0;
    w->parent  = NULL;
    w->visible = 0;
    ui_destroy_widget(w);
    return 0;
}

static int w_destroy(lua_State* L) {
    Widget* w = widgets_get(L, 1);
    if (!w) return 0;
    w->parent  = NULL;
    w->visible = 0;
    ui_destroy_widget(w);
    return 0;
}

static int w_is_valid(lua_State* L) {
    Widget* w = widgets_get(L, 1);
    lua_pushboolean(L, w != NULL);
    return 1;
}

static int w_noop(lua_State* L) {
    (void)L;
    return 0;
}

static int l_new_object_from_path(lua_State* L) {
    const char* path = luaL_optstring(L, 1, "");
    if (strstr(path, "CanvasPanel")) { new_widget(L, W_CANVAS);     return 1; }
    if (strstr(path, "Border"))      { new_widget(L, W_BORDER);     return 1; }
    if (strstr(path, "TextBlock"))   { new_widget(L, W_TEXTTBLOCK); return 1; }
    if (strstr(path, "Image"))       { new_widget(L, W_IMAGE);      return 1; }
    lua_pushnil(L);
    return 1;
}

// ══════════════════════════════════════════════════════════════════
// Registration
// ══════════════════════════════════════════════════════════════════
void widgets_register(lua_State* L) {
    luaL_newmetatable(L, MT_WIDGET);
    lua_pushcfunction(L, widget_gc);
    lua_setfield(L, -2, "__gc");

    lua_newtable(L);
    #define M(name, fn) lua_pushcfunction(L, fn); lua_setfield(L, -2, name)
    M("SetBrushColor",           w_set_brush_color);
    M("SetColorAndOpacity",      w_set_color_and_opacity);
    M("SetWidgetVisibility",     w_set_visibility);
    M("SetVisibility",           w_set_visibility);
    M("SetText",                 w_set_text);
    M("SetPosition",             w_set_position);
    M("SetSize",                 w_set_size);
    M("SetRenderAngle",          w_set_render_angle);
    M("SetRenderTransformAngle", w_set_render_angle);
    M("SetZOrder",               w_set_zorder);
    M("AddChildToCanvas",        w_add_child);
    M("AddChild",                w_add_child);
    M("RemoveFromParent",        w_remove_parent);
    M("ConditionalBeginDestroy", w_destroy);
    M("IsValid",                 w_is_valid);
    M("SetAutoSize",             w_noop);
    M("SetAlignment",            w_noop);
    M("SetFont",                 w_noop);
    #undef M
    lua_setfield(L, -2, "__index");
    lua_pop(L, 1);

    lua_register(L, "CanvasPanel",       w_canvas_new);
    lua_register(L, "Border",            w_border_new);
    lua_register(L, "TextBlock",         w_textblock_new);
    lua_register(L, "Image",             w_image_new);
    lua_register(L, "NewObjectFromPath", l_new_object_from_path);
}
