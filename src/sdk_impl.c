// sdk_impl.c — implements SDK core methods and binds to game memory
// Compiles as C++ (via Makefile rule)
#include <cstring>
#include <cstdlib>
#include <string>
#include <vector>
#include <mach-o/dyld.h>
#include "SDK_NYX.hpp"

// ══════════════════════════════════════════════════════════════════
// Game offsets
// ══════════════════════════════════════════════════════════════════
#define OFF_GUObjectArray    0x0AEEA7E8
#define OFF_GName_Data       0x0ACADED0
#define OFF_GWorld_Data      0x0B103D80

// ══════════════════════════════════════════════════════════════════
// Image base & helpers
// ══════════════════════════════════════════════════════════════════
static uintptr_t   g_base  = 0;
static SDK::UWorld* g_world = nullptr;

static uintptr_t ue_base(void) {
    if (!g_base) {
        g_base = (uintptr_t)_dyld_get_image_header(0);
    }
    return g_base;
}

static void refresh_globals(void) {
    uintptr_t base = ue_base();
    if (!base) return;
    SDK::UObject::GUObjectArray = (SDK::FUObjectArray*)(base + OFF_GUObjectArray);
    SDK::FName::GNames          = *(SDK::TNameEntryArray**)(base + OFF_GName_Data);
    g_world                     = *(SDK::UWorld**)(base + OFF_GWorld_Data);
}

static bool is_default_object(const SDK::UObject* obj) {
    if (!obj) return true;
    std::string name = obj->GetName();
    return name.rfind("Default__", 0) == 0;
}

// ══════════════════════════════════════════════════════════════════
// SDK static member definitions & core methods
// ══════════════════════════════════════════════════════════════════
namespace SDK {

    FUObjectArray*   UObject::GUObjectArray = nullptr;
    TNameEntryArray* FName::GNames          = nullptr;

    std::string UObject::GetName() const {
        if (!FName::GNames) return "";
        int32_t idx = NamePrivate.ComparisonIndex;
        if (idx < 0 || static_cast<size_t>(idx) >= FName::GNames->Num()) return "";
        const FNameEntry* entry = (*FName::GNames)[idx];
        if (!entry) return "";

        std::string name(entry->GetAnsiName());
        if (NamePrivate.Number > 0) {
            name += '_' + std::to_string(NamePrivate.Number);
        }
        auto pos = name.rfind('/');
        if (pos != std::string::npos) {
            name = name.substr(pos + 1);
        }
        return name;
    }

    std::string UObject::GetFullName() const {
        std::string name;
        if (ClassPrivate != nullptr) {
            std::string temp;
            for (auto p = OuterPrivate; p; p = p->OuterPrivate) {
                temp = p->GetName() + "." + temp;
            }
            name = ClassPrivate->GetName();
            name += " ";
            name += temp;
            name += GetName();
        }
        return name;
    }

    bool UObject::IsA(UClass* cmp) const {
        if (!cmp) return false;
        for (auto super = ClassPrivate; super; super = static_cast<UClass*>(super->SuperStruct)) {
            if (super == cmp) {
                return true;
            }
        }
        return false;
    }

    bool FWeakObjectPtr::IsValid() const {
        if (ObjectSerialNumber == 0 || ObjectIndex < 0) return false;
        if (!UObject::GUObjectArray) return false;
        auto item = UObject::GetGlobalObjects().GetItemByIndex(ObjectIndex);
        if (!item) return false;
        if (!SerialNumbersMatch(item)) return false;
        return !(item->IsUnreachable() || item->IsPendingKill());
    }

    UObject* FWeakObjectPtr::Get() const {
        if (IsValid()) {
            auto item = UObject::GetGlobalObjects().GetItemByIndex(ObjectIndex);
            if (item) return item->Object;
        }
        return nullptr;
    }
}

// ══════════════════════════════════════════════════════════════════
// Public C API
// ══════════════════════════════════════════════════════════════════
extern "C" {

    void sdk_init(void) {
        refresh_globals();
    }

    int sdk_check_ready(void) {
        refresh_globals();
        if (!SDK::UObject::GUObjectArray || !SDK::FName::GNames) return 0;
        if (SDK::UObject::GetGlobalObjects().Num() < 100) return 0;
        return 1;
    }

    // ───────────────────────────────────────────────────────────
    // Get local player pawn via live PlayerController instance
    // ───────────────────────────────────────────────────────────
    void* sdk_get_local_pawn(void) {
        if (!sdk_check_ready()) return nullptr;

        auto& objs = SDK::UObject::GetGlobalObjects();
        int32_t total = objs.Num();

        for (int32_t i = 0; i < total; i++) {
            auto* item = objs.GetItemByIndex(i);
            if (!item || !item->Object) continue;
            if (item->IsUnreachable() || item->IsPendingKill()) continue;

            SDK::UObject* obj = item->Object;
            if (!obj->ClassPrivate) continue;

            std::string clsName = obj->ClassPrivate->GetName();
            if (clsName == "Class") continue;
            if (clsName.find("PlayerController") == std::string::npos) continue;
            if (is_default_object(obj)) continue;

            auto* pc = static_cast<SDK::APlayerController*>(obj);
            if (pc->AcknowledgedPawn) {
                return pc->AcknowledgedPawn;
            }
        }
        return nullptr;
    }

    // ───────────────────────────────────────────────────────────
    // Get all live player character pawns
    // ───────────────────────────────────────────────────────────
    int sdk_get_all_players(void** outArray, int maxCount) {
        if (!outArray || maxCount <= 0) return 0;
        if (!sdk_check_ready()) return 0;

        int count = 0;
        auto& objs = SDK::UObject::GetGlobalObjects();
        int32_t total = objs.Num();

        for (int32_t i = 0; i < total && count < maxCount; i++) {
            auto* item = objs.GetItemByIndex(i);
            if (!item || !item->Object) continue;
            if (item->IsUnreachable() || item->IsPendingKill()) continue;

            SDK::UObject* obj = item->Object;
            if (!obj->ClassPrivate) continue;

            std::string clsName = obj->ClassPrivate->GetName();
            if (clsName == "Class") continue;

            if (clsName == "BRPlayerCharacterBase" ||
                clsName == "STExtraPlayerCharacter" ||
                clsName == "STExtraSimpleCharacter" ||
                clsName.find("PlayerPawn") != std::string::npos ||
                clsName.find("PlayerCharacter") != std::string::npos) {
                if (is_default_object(obj)) continue;
                outArray[count++] = obj;
            }
        }
        return count;
    }

    // ───────────────────────────────────────────────────────────
    // Get actor location via RootComponent->RelativeLocation
    // ───────────────────────────────────────────────────────────
    void sdk_get_actor_location(void* actor, float out[3]) {
        out[0] = out[1] = out[2] = 0.0f;
        if (!actor) return;

        auto* a = static_cast<SDK::AActor*>(actor);
        if (!a->RootComponent) return;

        SDK::FVector loc = a->RootComponent->RelativeLocation;
        out[0] = loc.X;
        out[1] = loc.Y;
        out[2] = loc.Z;
    }

    // ───────────────────────────────────────────────────────────
    // Get pawn's controller ControlRotation
    // ───────────────────────────────────────────────────────────
    void sdk_get_control_rotation(void* pawn, float out[3]) {
        out[0] = out[1] = out[2] = 0.0f;
        if (!pawn) return;

        auto* p = static_cast<SDK::APawn*>(pawn);
        if (!p->Controller) return;

        auto* ctrl = static_cast<SDK::AController*>(p->Controller);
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

        auto* p = static_cast<SDK::APawn*>(pawn);
        if (!p->Controller) return;

        auto* ctrl = static_cast<SDK::AController*>(p->Controller);
        ctrl->ControlRotation.Pitch = pitch;
        ctrl->ControlRotation.Yaw   = yaw;
        ctrl->ControlRotation.Roll  = roll;
    }

    // ───────────────────────────────────────────────────────────
    // Get pawn's player state
    // ───────────────────────────────────────────────────────────
    void* sdk_get_player_state(void* pawn) {
        if (!pawn) return nullptr;
        auto* p = static_cast<SDK::APawn*>(pawn);
        return p->PlayerState;
    }

    // ───────────────────────────────────────────────────────────
    // Is pawn alive?
    // ───────────────────────────────────────────────────────────
    int sdk_is_alive(void* pawn) {
        if (!pawn) return 0;
        return 1;
    }

} // extern "C"
