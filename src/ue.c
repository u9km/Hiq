#include "ue.h"
#include "offsets.h"
#include <mach-o/dyld.h>
#include <string.h>
#include <stdio.h>

static uintptr_t g_base = 0;

uintptr_t ue_base(void) {
    if (!g_base) g_base = (uintptr_t)_dyld_get_image_header(0);
    return g_base;
}

void* ue_GWorld(void) {
    return *(void**)(ue_base() + OFF_GWorld_Data);
}

void** ue_GUObjectArray(void) {
    return (void**)(ue_base() + OFF_GUObjectArray);
}

void* ue_GNameChunk(int32_t index) {
    void** gnames = (void**)(ue_base() + OFF_GName_Data);
    int32_t chunk = index >> 14;
    int32_t within = index & 0x3FFF;
    if (!gnames || !gnames[chunk]) return NULL;
    void** entries = (void**)gnames[chunk];
    return entries ? entries[within] : NULL;
}

int ue_FNameToString(FName n, char* out, size_t outsz) {
    void* entry = ue_GNameChunk(n.Index);
    if (!entry) { if (outsz) out[0] = 0; return 0; }
    // UE 4.7: header int32, then char[]
    const char* str = (const char*)((uint8_t*)entry + 4);
    size_t i = 0;
    while (i < outsz - 1 && str[i]) { out[i] = str[i]; i++; }
    out[i] = 0;
    return (int)i;
}

UObject* ue_FindObject(const char* className, const char* name) {
    void* arr = ue_GUObjectArray();
    if (!arr) return NULL;
    // FUObjectArray layout: skip int32 fields, then chunked array
    void** chunks = *(void***)((uint8_t*)arr + 0x10);
    int32_t numElements = *(int32_t*)((uint8_t*)arr + 0x18);
    if (!chunks || numElements <= 0) return NULL;

    for (int32_t i = 0; i < numElements; i++) {
        int32_t chunk = i >> 16;
        int32_t within = i & 0xFFFF;
        void** entries = (void**)chunks[chunk];
        if (!entries) continue;
        void* item = entries[within];
        if (!item) continue;
        UObject* obj = (UObject*)*(void**)item;  // first field is object ptr
        if (!obj) continue;

        char objName[256];
        ue_FNameToString(obj->Name, objName, sizeof(objName));

        if (name && strcmp(objName, name) != 0) continue;

        UObject* cls = (UObject*)obj->Class;
        if (!cls) continue;
        char clsName[256];
        ue_FNameToString(cls->Name, clsName, sizeof(clsName));
        if (className && strcmp(clsName, className) != 0) continue;

        return obj;
    }
    return NULL;
}

UObject* ue_FindClass(const char* className) {
    return ue_FindObject("Class", className);
}

void ue_ProcessEvent(UObject* obj, UObject* func, void* params) {
    if (!obj || !func) return;
    void** vt = (void**)obj->VTable;
    typedef void (*PE)(void*, void*, void*);
    PE pe = (PE)vt[PROCESS_EVENT_VTABLE];
    if (pe) pe(obj, func, params);
}

UObject* ue_FindFunction(const char* className, const char* funcName) {
    // UFunction lookup: search objects with matching name
    // Real implementation needs UClass->Children iteration
    char fullName[512];
    snprintf(fullName, sizeof(fullName), "%s", funcName);
    return ue_FindObject("Function", fullName);
}

FVector ue_GetActorLocation(UObject* actor) {
    FVector loc = {0, 0, 0};
    if (!actor) return loc;
    UObject* fn = ue_FindFunction("Actor", "K2_GetActorLocation");
    if (fn) ue_ProcessEvent(actor, fn, &loc);
    return loc;
}

int32_t ue_GetTeamID(UObject* actor) {
    int32_t team = -1;
    if (!actor) return team;
    UObject* fn = ue_FindFunction("Actor", "GetTeamID");
    if (fn) ue_ProcessEvent(actor, fn, &team);
    return team;
}

int ue_IsAlive(UObject* actor) {
    // Health > 0 check via known offset or ProcessEvent
    if (!actor) return 0;
    // try IsAlive UFUNCTION
    UObject* fn = ue_FindFunction("Character", "IsAlive");
    if (!fn) return 1;
    struct { uint8_t ret; } p = {0};
    ue_ProcessEvent(actor, fn, &p);
    return p.ret;
}

int ue_GetDistance(UObject* a, UObject* b) {
    if (!a || !b) return 999999;
    FVector la = ue_GetActorLocation(a);
    FVector lb = ue_GetActorLocation(b);
    float dx = la.X - lb.X, dy = la.Y - lb.Y, dz = la.Z - lb.Z;
    return (int)(dx*dx + dy*dy + dz*dz);
}
