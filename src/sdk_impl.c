// sdk_impl.c — implement the missing SDK stubs, bind to game memory
#include "SDK_NYX.hpp"
#include <mach-o/dyld.h>
#include <string.h>
#include <stdlib.h>

#define OFF_GUObjectArray    0x0AEEA7E8
#define OFF_GName_Data       0x0ACADED0
#define OFF_GWorld_Data      0x0B103D80
#define PROCESS_EVENT_VTABLE 66

static uintptr_t g_base = 0;
static uintptr_t ue_base(void) {
    if (!g_base) g_base = (uintptr_t)_dyld_get_image_header(0);
    return g_base;
}

// ══════════════════════════════════════════════════════════════════
// Bind SDK static members
// ══════════════════════════════════════════════════════════════════
namespace SDK {

    TUObjectArray* UObject::GObjects = nullptr;
    FNamePool*     UObject::GNames   = nullptr;
    UWorld*        UWorld::GWorld    = nullptr;

    // Implement ProcessEvent — called by all SDK UFUNCTION wrappers
    void UObject::ProcessEvent(class UFunction* func, void* params) {
        if (!this || !func) return;
        void** vt = *(void***)this;
        if (!vt) return;
        typedef void (*PE_t)(void*, void*, void*);
        PE_t pe = (PE_t)vt[PROCESS_EVENT_VTABLE];
        if (pe) pe(this, func, params);
    }

    // Implement FindClass — iterate GObjects
    UClass* UObject::FindClass(const char* className) {
        if (!GObjects) return nullptr;

        // "Class Engine.Actor" → find short name "Actor"
        const char* dot = strrchr(className, '.');
        const char* shortName = dot ? dot + 1 : className;

        for (int32_t i = 0; i < GObjects->NumElements(); i++) {
            UObject* obj = (*GObjects)[i];
            if (!obj) continue;

            // Check if this object is a UClass
            auto* objClass = (UClass*)obj->Class;
            if (!objClass) continue;

            std::string clsName = obj->GetName();
            if (clsName != shortName) continue;

            std::string outerName = objClass->GetName();
            if (outerName == "Class") {
                return (UClass*)obj;
            }
        }
        return nullptr;
    }

    // Implement FindObject — search by full or short name
    UObject* UObject::FindObject(const char* fullName) {
        if (!GObjects) return nullptr;
        const char* dot = strrchr(fullName, '.');
        const char* shortName = dot ? dot + 1 : fullName;

        for (int32_t i = 0; i < GObjects->NumElements(); i++) {
            UObject* obj = (*GObjects)[i];
            if (!obj) continue;
            std::string name = obj->GetName();
            if (name == shortName) return obj;
        }
        return nullptr;
    }
}

// ══════════════════════════════════════════════════════════════════
// Initialize SDK — call from main before any SDK usage
// ══════════════════════════════════════════════════════════════════
extern "C" void sdk_init(void) {
    SDK::UObject::GObjects = (SDK::TUObjectArray*)(ue_base() + OFF_GUObjectArray);
    SDK::UObject::GNames   = (SDK::FNamePool*)(ue_base() + OFF_GName_Data);
    SDK::UWorld::GWorld    = *(SDK::UWorld**)(ue_base() + OFF_GWorld_Data);
}

// ══════════════════════════════════════════════════════════════════
// Convenience wrappers for bindings.c
// ══════════════════════════════════════════════════════════════════

// Get local player pawn via PlayerController
extern "C" SDK::APawn* sdk_get_local_pawn(void) {
    auto* pc = (SDK::APlayerController*)SDK::UObject::FindObject(
        "Class ShadowTrackerExtra.STExtraPlayerController");
    if (!pc) pc = (SDK::APlayerController*)SDK::UObject::FindObject(
        "Class Engine.PlayerController");
    if (!pc) return nullptr;
    return pc->AcknowledgedPawn;
}

// Get all players as array
extern "C" int sdk_get_all_players(SDK::APawn** outArray, int maxCount) {
    if (!SDK::UObject::GObjects) return 0;

    int count = 0;
    for (int32_t i = 0; i < SDK::UObject::GObjects->NumElements() && count < maxCount; i++) {
        SDK::UObject* obj = (*SDK::UObject::GObjects)[i];
        if (!obj) continue;

        std::string clsName = obj->Class ? obj->Class->GetName() : "";
        if (clsName == "BRPlayerCharacterBase" || 
            clsName == "STExtraPlayerCharacter") {
            outArray[count++] = (SDK::APawn*)obj;
        }
    }
    return count;
}
