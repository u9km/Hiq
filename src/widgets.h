#pragma once
#include "lua.h"

typedef enum {
    W_NONE = 0, W_BORDER, W_TEXTTBLOCK, W_IMAGE, W_CANVAS, W_SLOT
} WidgetType;

typedef struct Widget {
    WidgetType type;
    void*      native;    // UIView* / UILabel* / UIImageView* etc
    struct Widget* parent;
    float x, y, w, h;
    float r, g, b, a;
    float angle;
    int   visible;
    int   zorder;
    char  text[256];
} Widget;

void widgets_register(lua_State* L);
Widget* widgets_get(lua_State* L, int idx);
void widgets_create_uiwindow(void);
