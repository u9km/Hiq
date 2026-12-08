#pragma once
#include <stdint.h>
#include <stddef.h>

typedef struct FName { int32_t Index; int32_t Number; } FName;
typedef struct FVector { float X, Y, Z; } FVector;
typedef struct FRotator { float Pitch, Yaw, Roll; } FRotator;

typedef struct UObject {
    void**   VTable;
    int32_t  ObjectFlags;
    int32_t  InternalIndex;
    void*    Class;
    FName    Name;
    void*    Outer;
} UObject;

uintptr_t ue_base(void);
void*     ue_GWorld(void);
void**    ue_GUObjectArray(void);
void*     ue_GNameChunk(int32_t index);
int       ue_FNameToString(FName n, char* out, size_t outsz);
UObject*  ue_FindObject(const char* className, const char* name);
UObject*  ue_FindClass(const char* className);

// ProcessEvent
void ue_ProcessEvent(UObject* obj, UObject* func, void* params);
UObject* ue_FindFunction(const char* className, const char* funcName);
FVector ue_GetActorLocation(UObject* actor);
int32_t ue_GetTeamID(UObject* actor);
int     ue_IsAlive(UObject* actor);
int     ue_GetDistance(UObject* a, UObject* b);
