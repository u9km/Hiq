// sdk_impl.c — implements SDK stubs, binds to game memory
// Compiles as C++ (via Makefile rule)
#include "SDK_NYX.hpp"
#include <mach-o/dyld.h>
#include <string.h>
#include <stdlib.h>

// ══════════════════════════════════════════════════════════════════
// Game offsets
// ══════════════════════════════════════════════════════════════════
#define OFF_GUObjectArray    0x0AEEA7E8
#define OFF_GName_Data       0x0ACADED0
#define OFF_GWorld_Data      0x0B103D80

#define PROCESS_EVENT_VTABLE 66

// ══════════════════════════════════════════════════════════════════
// Image base
// ══════════════════════════════════════════════════════════════════
static uintptr_t g_base = 0;

static uintptr_t ue_base(void) {
    if (!g_base) {
        g_base = (uintptr_t)_dyld_get_image_header(0);
    }
    return g_base;
}

// ══════════════════════════════════════════════════════════════════
// SDK static member bindings
// ══════════════════════════════════════════════════════════════════
namespace SDK {

    TUObjectArray* UObject::GObjects = nullptr;
    FNamePool*     UObject::GNames   = nullptr;
    UWorld*        UWorld::GWorld    = nullptr;

    // ───────────────────────────────────────────────────────────
    // ProcessEvent — call any UFUNCTION on any UObject
    // ───────────────────────────────────────────────────────────
    void UObject::ProcessEvent(class UFunction* func, void* params) {
        if (!this || !func) return;
        void** vt = *(void***)this;
        if (!vt) return;
        typedef void (*PE_t)(void*, void*, void*);
        PE_t pe = (PE_t)vt[PROCESS_EVENT_VTABLE];
        if (pe) pe(this, func, params);
    }

    // ───────────────────────────────────────────────────────────
    // FindClass — search GObjects for a Class with matching name
    // ───────────────────────────────────────────────────────────
    UClass* UObject::FindClass(const char* className) {
        if (!GObjects || !className) return nullptr;

        const char* dot = strrchr(className, '.');
        const char* shortName = dot ? dot + 1 : className;

        int32_t total = GObjects->NumElements();
        for (int32_t i = 0; i < total; i++) {
            UObject* obj = (*GObjects)[i];
            if (!obj) continue;
            if (!obj->Class) continue;

            // Check object's class is "Class" (i.e. this obj IS a UClass)
            std::string clsName = obj->Class->GetName();
            if (clsName != "Class") continue;

            std::string objName = obj->GetName();
            if (objName == shortName) {
                return (UClass*)obj;
            }
        }
        return nullptr;
    }

    // ───────────────────────────────────────────────────────────
    // FindObject — search GObjects by short name
    // ───────────────────────────────────────────────────────────
    UObject* UObject::FindObject(const char* fullName) {
        if (!GObjects || !fullName) return nullptr;
        const char* dot = strrchr(fullName, '.');
        const char* shortName = dot ? dot + 1 : fullName;

        int32_t total = GObjects->NumElements();
        for (int32_t i = 0; i < total; i++) {
            UObject* obj = (*GObjects)[i];
            if (!obj) continue;
            std::string name = obj->GetName();
            if (name == shortName) return obj;
        }
        return nullptr;
    }
}

// ══════════════════════════════════════════════════════════════════
// Public C API
// ══════════════════════════════════════════════════════════════════
extern "C" {

    void sdk_init(void) {
        uintptr_t base = ue_base();
        SDK::UObject::GObjects = (SDK::TUObjectArray*)(base + OFF_GUObjectArray);
        SDK::UObject::GNames   = (SDK::FNamePool*)(base + OFF_GName_Data);
        SDK::UWorld::GWorld    = *(SDK::UWorld**)(base + OFF_GWorld_Data);
    }

    int sdk_check_ready(void) {
        if (!SDK::UObject::GObjects) return 0;
        if (!SDK::UObject::GNames)   return 0;
        // Require at least 100 objects — means the game has loaded
        if (SDK::UObject::GObjects->NumElements() < 100) return 0;
        return 1;
    }

    // ───────────────────────────────────────────────────────────
    // Get local player pawn via AcknowledgedPawn
    // ───────────────────────────────────────────────────────────
    void* sdk_get_local_pawn(void) {
        if (!SDK::UObject::GObjects) return nullptr;

        // Try STExtraPlayerController first, then Engine.PlayerController
        const char* controllers[] = {
            "STExtraPlayerController",
            "PlayerController",
            nullptr
        };

        for (int i = 0; controllers[i]; i++) {
            SDK::UObject* obj = SDK::UObject::FindObject(controllers[i]);
            if (!obj) continue;
            auto* pc = (SDK::APlayerController*)obj;
            if (pc->AcknowledgedPawn) return pc->AcknowledgedPawn;
        }
        return nullptr;
    }

    // ───────────────────────────────────────────────────────────
    // Get all player character pawns
    // outArray: caller-allocated array of void*
    // maxCount: size of outArray
    // returns count actually written
    // ───────────────────────────────────────────────────────────
    int sdk_get_all_players(void** outArray, int maxCount) {
        if (!SDK::UObject::GObjects || !outArray || maxCount <= 0) return 0;

        int count = 0;
        int32_t total = SDK::UObject::GObjects->NumElements();

        for (int32_t i = 0; i < total && count < maxCount; i++) {
            SDK::UObject* obj = (*SDK::UObject::GObjects)[i];
            if (!obj) continue;
            if (!obj->Class) continue;

            std::string clsName = obj->Class->GetName();
            if (clsName == "BRPlayerCharacterBase" ||
                clsName == "STExtraPlayerCharacter" ||
                clsName == "STExtraSimpleCharacter") {
                outArray[count++] = obj;
            }
        }
        return count;
    }

    // ───────────────────────────────────────────────────────────
    // Get actor location via RootComponent->RelativeLocation
    // Returns {X, Y, Z} — or zeroes on failure
    // ───────────────────────────────────────────────────────────
    void sdk_get_actor_location(void* actor, float out[3]) {
        out[0] = out[1] = out[2] = 0.0f;
        if (!actor) return;

        auto* a = (SDK::AActor*)actor;
        if (!a->RootComponent) return;

        SDK::FVector loc = a->RootComponent->RelativeLocation;
        out[0] = loc.X;
        out[1] = loc.Y;
        out[2] = loc.Z;
    }

    // ───────────────────────────────────────────────────────────
    // Get pawn's controller ControlRotation
    // Returns {Pitch, Yaw, Roll}
    // ───────────────────────────────────────────────────────────
    void sdk_get_control_rotation(void* pawn, float out[3]) {
        out[0] = out[1] = out[2] = 0.0f;
        if (!pawn) return;

        auto* p = (SDK::APawn*)pawn;
        if (!p->Controller) return;

        auto* ctrl = (SDK::AController*)p->Controller;
        SDK::FRotator r = ctrl->ControlRotation;
        out[0] = r.Pitch;
        out[1] = r.Yaw;
        out[2] = r.Roll;
    }

    // ───────────────────────────────────────────────────────────
    // Set pawn's controller ControlRotation (aimbot write)
    // ───────────────────────────────────────────────────────────
    void sdk_set_control_rotation(void* pawn, float pitch, float yaw, float roll) {
        if (!pawn) return;

        auto* p = (SDK::APawn*)pawn;
        if (!p->Controller) return;

        auto* ctrl = (SDK::AController*)p->Controller;
        ctrl->ControlRotation.Pitch = pitch;
        ctrl->ControlRotation.Yaw   = yaw;
        ctrl->ControlRotation.Roll  = roll;
    }

    // ───────────────────────────────────────────────────────────
    // Get pawn's player state
    // ───────────────────────────────────────────────────────────
    void* sdk_get_player_state(void* pawn) {
        if (!pawn) return nullptr;
        auto* p = (SDK::APawn*)pawn;
        return p->PlayerState;
    }

    // ───────────────────────────────────────────────────────────
    // Is pawn alive?  Reads bIsDead / health via ProcessEvent
    // For now, we return 1 if the pointer is non-null.
    // Full implementation would read known offsets from BRPlayerCharacterBase.
    // ───────────────────────────────────────────────────────────
    int sdk_is_alive(void* pawn) {
        if (!pawn) return 0;
        return 1;
    }

} // extern "C"
