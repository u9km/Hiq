#include "lua.h"
#include "lauxlib.h"
#include "lualib.h"
#include "widgets.h"
#include <stdlib.h>
#include <string.h>

extern void ui_create_view_for_widget(Widget* w);
extern void ui_update_widget(Widget* w);
extern void ui_destroy_widget(Widget* w);

static int widget_gc(lua_State* L) {
    Widget** pw = (Widget**)luaL_checkudata(L, 1, "Widget");
    if (pw && *pw) {
        ui_destroy_widget(*pw);
        free(*pw);
        *pw = NULL;
    }
    return 0;
}

static Widget* new_widget(lua_State* L, WidgetType type) {
    Widget** pw = (Widget**)lua_newuserdata(L, sizeof(Widget*));
    *pw = calloc(1, sizeof(Widget));
    (*pw)->type = type;
    (*pw)->visible = 1;
    (*pw)->zorder = 0;
    (*pw)->r = (*pw)->g = (*pw)->b = (*pw)->a = 1.0f;
    luaL_getmetatable(L, "Widget");
    lua_setmetatable(L, -2);
    return *pw;
}

Widget* widgets_get(lua_State* L, int idx) {
    Widget** pw = (Widget**)luaL_checkudata(L, idx, "Widget");
    return pw ? *pw : NULL;
}

// --- constructors ---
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

// --- methods ---
static int w_set_brush_color(lua_State* L) {
    Widget* w = widgets_get(L, 1);
    if (!w) return 0;
    if (lua_istable(L, 2)) {
        lua_getfield(L, 2, "R"); w->r = lua_tonumber(L, -1); lua_pop(L, 1);
        lua_getfield(L, 2, "G"); w->g = lua_tonumber(L, -1); lua_pop(L, 1);
        lua_getfield(L, 2, "B"); w->b = lua_tonumber(L, -1); lua_pop(L, 1);
        lua_getfield(L, 2, "A"); w->a = lua_tonumber(L, -1); lua_pop(L, 1);
    }
    ui_update_widget(w);
    return 0;
}

static int w_set_visibility(lua_State* L) {
    Widget* w = widgets_get(L, 1);
    if (!w) return 0;
    int vis = (int)luaL_checkinteger(L, 2);
    w->visible = (vis != 1) ? 1 : 0;  // Collapsed=1 → hide
    ui_update_widget(w);
    return 0;
}

static int w_set_text(lua_State* L) {
    Widget* w = widgets_get(L, 1);
    if (!w) return 0;
    const char* t = luaL_checkstring(L, 2);
    strncpy(w->text, t, sizeof(w->text) - 1);
    ui_update_widget(w);
    return 0;
}

static int w_set_position(lua_State* L) {
    Widget* w = widgets_get(L, 1);
    if (!w) return 0;
    if (lua_istable(L, 2)) {
        lua_getfield(L, 2, "X"); w->x = lua_tonumber(L, -1); lua_pop(L, 1);
        lua_getfield(L, 2, "Y"); w->y = lua_tonumber(L, -1); lua_pop(L, 1);
    }
    ui_update_widget(w);
    return 0;
}

static int w_set_size(lua_State* L) {
    Widget* w = widgets_get(L, 1);
    if (!w) return 0;
    if (lua_istable(L, 2)) {
        lua_getfield(L, 2, "X"); w->w = lua_tonumber(L, -1); lua_pop(L, 1);
        lua_getfield(L, 2, "Y"); w->h = lua_tonumber(L, -1); lua_pop(L, 1);
    }
    ui_update_widget(w);
    return 0;
}

static int w_set_render_angle(lua_State* L) {
    Widget* w = widgets_get(L, 1);
    if (!w) return 0;
    w->angle = luaL_checknumber(L, 2);
    ui_update_widget(w);
    return 0;
}

static int w_set_zorder(lua_State* L) {
    Widget* w = widgets_get(L, 1);
    if (!w) return 0;
    w->zorder = (int)luaL_checkinteger(L, 2);
    ui_update_widget(w);
    return 0;
}

static int w_add_child(lua_State* L) {
    Widget* parent = widgets_get(L, 1);
    Widget* child  = widgets_get(L, 2);
    if (parent && child) child->parent = parent;
    // return a fake slot (child itself for simplicity)
    lua_pushvalue(L, 2);
    return 1;
}

static int w_remove_parent(lua_State* L) {
    Widget* w = widgets_get(L, 1);
    if (w && w->parent) w->parent = NULL;
    return 0;
}

static int w_destroy(lua_State* L) { return 0; }
static int w_set_autosize(lua_State* L) { return 0; }
static int w_set_alignment(lua_State* L) { return 0; }
static int w_set_font(lua_State* L) { return 0; }
static int w_set_color_and_opacity(lua_State* L) { return 0; }

static int l_new_object_from_path(lua_State* L) {
    const char* path = luaL_checkstring(L, 1);
    if (strstr(path, "CanvasPanel")) { new_widget(L, W_CANVAS); return 1; }
    if (strstr(path, "Border"))      { new_widget(L, W_BORDER); return 1; }
    if (strstr(path, "TextBlock"))   { new_widget(L, W_TEXTTBLOCK); return 1; }
    if (strstr(path, "Image"))       { new_widget(L, W_IMAGE); return 1; }
    lua_pushnil(L);
    return 1;
}

void widgets_register(lua_State* L) {
    luaL_newmetatable(L, "Widget");
    lua_pushcfunction(L, widget_gc);
    lua_setfield(L, -2, "__gc");

    // methods table
    lua_newtable(L);
    #define M(name, fn) lua_pushcfunction(L, fn); lua_setfield(L, -2, name)
    M("SetBrushColor", w_set_brush_color);
    M("SetWidgetVisibility", w_set_visibility);
    M("SetText", w_set_text);
    M("SetPosition", w_set_position);
    M("SetSize", w_set_size);
    M("SetRenderAngle", w_set_render_angle);
    M("SetZOrder", w_set_zorder);
    M("AddChildToCanvas", w_add_child);
    M("RemoveFromParent", w_remove_parent);
    M("ConditionalBeginDestroy", w_destroy);
    M("SetAutoSize", w_set_autosize);
    M("SetAlignment", w_set_alignment);
    M("SetFont", w_set_font);
    M("SetColorAndOpacity", w_set_color_and_opacity);
    #undef M
    lua_setfield(L, -2, "__index");
    lua_pop(L, 1);

    // constructors
    lua_register(L, "CanvasPanel", w_canvas_new);
    lua_register(L, "Border", w_border_new);
    lua_register(L, "TextBlock", w_textblock_new);
    lua_register(L, "Image", w_image_new);

    lua_register(L, "NewObjectFromPath", l_new_object_from_path);
}
