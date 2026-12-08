// src/sdk_impl.c — Super crash-safe & high-performance SDK runtime (C++17 / iOS arm64)
#include "SDK_NYX.hpp"
#include <cmath>
#include <cstdint>
#include <cstdlib>
#include <cstring>
#include <mach-o/dyld.h>
#include <mach/mach.h>
#include <string>
#include <type_traits>
#include <vector>

#define NYX_API __attribute__((visibility("default"))) __attribute__((used))

// ══════════════════════════════════════════════════════════════════
// Verified Game Virtual Addresses (IDA 0x10... — paired with dyld slide)
// ══════════════════════════════════════════════════════════════════
#define VA_GUObjectArray        0x10AEEA7E8ULL
#define VA_GName_Data           0x10ACADED0ULL
#define VA_GName_Func           0x105487F70ULL
#define VA_GWorld_Data          0x10B103D80ULL
#define VA_GWorld_Func          0x10223CD4CULL
#define VA_ActorArray_Func      0x106800304ULL

#define USE_ACTOR_ARRAY_DECRYPT 1
#define OFF_LEVEL_ACTORS_ENC    0xA0ULL

#ifndef M_PI
#define M_PI 3.14159265358979323846
#endif

// ══════════════════════════════════════════════════════════════════
// Runtime State
// ══════════════════════════════════════════════════════════════════
static uintptr_t               g_slide       = 0;
static bool                    g_slide_init  = false;
static SDK::UWorld*            g_world       = nullptr;
static SDK::APlayerController* g_cached_pc   = nullptr;
static float                   g_screen_w    = 844.0f;
static float                   g_screen_h    = 390.0f;

struct RawTArray {
    uintptr_t Data;
    int32_t   Count;
    int32_t   Max;
};

struct ClassCacheEntry {
    uintptr_t cls_ptr;
    int8_t    state; // 0 = empty, 1 = not player, 2 = player
};
static constexpr size_t CLASS_CACHE_SIZE = 512;
static ClassCacheEntry  g_class_cache[CLASS_CACHE_SIZE] = {};
static uintptr_t        g_cache_world = 0;

static inline void reset_class_cache(void) {
    std::memset(g_class_cache, 0, sizeof(g_class_cache));
}

// ══════════════════════════════════════════════════════════════════
// Safe Memory & Pointer Validation (iOS arm64 / arm64e)
// ══════════════════════════════════════════════════════════════════
static inline uintptr_t strip_ptr(uintptr_t ptr) {
    return ptr & 0x000000FFFFFFFFFFULL;
}

static inline bool is_valid_ptr(uintptr_t ptr) {
    uintptr_t clean = strip_ptr(ptr);
    return (clean >= 0x100000000ULL && clean <= 0x000000FFFFFFFFFFULL && (clean & 0x3ULL) == 0);
}

static inline uintptr_t ue_slide(void) {
    if (!g_slide_init) {
        g_slide = static_cast<uintptr_t>(_dyld_get_image_vmaddr_slide(0));
        g_slide_init = true;
    }
    return g_slide;
}

template <typename T>
static inline bool safe_read(uintptr_t addr, T& out) {
    uintptr_t clean = strip_ptr(addr);
    if (clean < 0x100000000ULL || clean > 0x000000FFFFFFFFFFULL) return false;
    vm_size_t out_size = 0;
    kern_return_t kr = vm_read_overwrite(
        mach_task_self(),
        static_cast<vm_address_t>(clean),
        sizeof(T),
        reinterpret_cast<vm_address_t>(&out),
        &out_size
    );
    return (kr == KERN_SUCCESS && out_size == sizeof(T));
}

static bool safe_read_cstr(uintptr_t addr, char* dst, size_t max_len) {
    if (!dst || max_len < 2) return false;
    dst[0] = '\0';
    uintptr_t clean = strip_ptr(addr);
    if (clean < 0x100000000ULL || clean > 0x000000FFFFFFFFFFULL) return false;

    size_t to_read = max_len - 1;
    vm_size_t out_size = 0;
    kern_return_t kr = vm_read_overwrite(
        mach_task_self(),
        static_cast<vm_address_t>(clean),
        to_read,
        reinterpret_cast<vm_address_t>(dst),
        &out_size
    );
    if (kr != KERN_SUCCESS && to_read > 32) {
        kr = vm_read_overwrite(
            mach_task_self(),
            static_cast<vm_address_t>(clean),
            32,
            reinterpret_cast<vm_address_t>(dst),
            &out_size
        );
    }
    if (kr != KERN_SUCCESS || out_size == 0) {
        dst[0] = '\0';
        return false;
    }
    dst[out_size] = '\0';
    return dst[0] != '\0';
}

static bool is_valid_uobject_ptr(uintptr_t addr) {
    if (!is_valid_ptr(addr)) return false;
    uintptr_t vtable = 0;
    uintptr_t cls    = 0;
    if (!safe_read(addr + 0x00, vtable) || !is_valid_ptr(vtable)) return false;
    if (!safe_read(addr + 0x10, cls)    || !is_valid_ptr(cls))    return false;
    return true;
}

static bool is_valid_name_array(uintptr_t addr) {
    if (!is_valid_ptr(addr)) return false;
    uintptr_t first_chunk = 0;
    int32_t   num_elems   = 0;
    int32_t   num_chunks  = 0;
    if (!safe_read(addr + 0x000, first_chunk) || !is_valid_ptr(first_chunk)) return false;
    if (!safe_read(addr + 0x400, num_elems))  return false;
    if (!safe_read(addr + 0x404, num_chunks)) return false;
    return (num_elems > 100 && num_elems < 2000000 && num_chunks > 0 && num_chunks <= 128);
}

static bool is_valid_actor_tarray(uintptr_t addr, RawTArray& out_arr) {
    if (!is_valid_ptr(addr)) return false;
    if (!safe_read(addr, out_arr)) return false;
    if (!is_valid_ptr(out_arr.Data)) return false;
    if (out_arr.Count <= 0 || out_arr.Count > 16384) return false;
    if (out_arr.Max < out_arr.Count || out_arr.Max > 65536) return false;
    return true;
}

static bool is_default_object(const SDK::UObject* obj) {
    if (!obj) return true;
    std::string name = obj->GetName();
    return name.empty() || name.rfind("Default__", 0) == 0;
}

static bool is_player_class(SDK::UClass* cls) {
    uintptr_t key = strip_ptr(reinterpret_cast<uintptr_t>(cls));
    if (!is_valid_uobject_ptr(key)) return false;

    size_t idx = (key >> 4) & (CLASS_CACHE_SIZE - 1);
    for (size_t step = 0; step < 16; step++) {
        auto& slot = g_class_cache[(idx + step) & (CLASS_CACHE_SIZE - 1)];
        if (slot.cls_ptr == key && slot.state != 0) {
            return slot.state == 2;
        }
        if (slot.state == 0) {
            std::string clsName = cls->GetName();
            bool match = (clsName != "Class") && (
                clsName == "BRPlayerCharacterBase" ||
                clsName == "STExtraPlayerCharacter" ||
                clsName == "STExtraSimpleCharacter" ||
                clsName.find("PlayerPawn") != std::string::npos ||
                clsName.find("PlayerCharacter") != std::string::npos
            );
            slot.cls_ptr = key;
            slot.state   = match ? 2 : 1;
            return match;
        }
    }

    std::string clsName = cls->GetName();
    return (clsName != "Class") && (
        clsName == "BRPlayerCharacterBase" ||
        clsName == "STExtraPlayerCharacter" ||
        clsName == "STExtraSimpleCharacter" ||
        clsName.find("PlayerPawn") != std::string::npos ||
        clsName.find("PlayerCharacter") != std::string::npos
    );
}

// ══════════════════════════════════════════════════════════════════
// SFINAE Traits
// ══════════════════════════════════════════════════════════════════
template <typename T, typename = void>
struct has_persistent_level : std::false_type {};
template <typename T>
struct has_persistent_level<T, std::void_t<decltype(std::declval<T*>()->PersistentLevel)>> : std::true_type {};

template <typename T, typename = void>
struct has_owning_gi : std::false_type {};
template <typename T>
struct has_owning_gi<T, std::void_t<decltype(std::declval<T*>()->OwningGameInstance)>> : std::true_type {};

template <typename T, typename = void>
struct has_local_players : std::false_type {};
template <typename T>
struct has_local_players<T, std::void_t<decltype(std::declval<T*>()->LocalPlayers)>> : std::true_type {};

template <typename T, typename = void>
struct has_player_ctrl : std::false_type {};
template <typename T>
struct has_player_ctrl<T, std::void_t<decltype(std::declval<T*>()->PlayerController)>> : std::true_type {};

template <typename T, typename = void>
struct has_cam_mgr : std::false_type {};
template <typename T>
struct has_cam_mgr<T, std::void_t<decltype(std::declval<T*>()->PlayerCameraManager)>> : std::true_type {};

template <typename T, typename = void>
struct has_cam_cache_priv : std::false_type {};
template <typename T>
struct has_cam_cache_priv<T, std::void_t<decltype(std::declval<T*>()->CameraCachePrivate)>> : std::true_type {};

template <typename T, typename = void>
struct has_cam_cache : std::false_type {};
template <typename T>
struct has_cam_cache<T, std::void_t<decltype(std::declval<T*>()->CameraCache)>> : std::true_type {};

// ══════════════════════════════════════════════════════════════════
// Encrypted Globals Resolution
// ══════════════════════════════════════════════════════════════════
typedef uintptr_t (*DecryptFn_t)(uintptr_t);

static void refresh_globals(void) {
    uintptr_t slide = ue_slide();

    if (!SDK::UObject::GUObjectArray) {
        uintptr_t obj_arr_addr = slide + VA_GUObjectArray;
        if (is_valid_ptr(obj_arr_addr)) {
            uintptr_t objects_ptr = 0;
            int32_t   max_elems   = 0;
            int32_t   num_elems   = 0;
            if (safe_read(obj_arr_addr + 0x10, objects_ptr) &&
                safe_read(obj_arr_addr + 0x18, max_elems) &&
                safe_read(obj_arr_addr + 0x1C, num_elems) &&
                is_valid_ptr(objects_ptr) && num_elems > 0 && num_elems <= max_elems) {
                SDK::UObject::GUObjectArray = reinterpret_cast<SDK::FUObjectArray*>(obj_arr_addr);
            } else {
                uintptr_t deref_arr = 0;
                if (safe_read(obj_arr_addr, deref_arr) && is_valid_ptr(deref_arr)) {
                    SDK::UObject::GUObjectArray = reinterpret_cast<SDK::FUObjectArray*>(strip_ptr(deref_arr));
                }
            }
        }
    }

    if (!SDK::FName::GNames || !is_valid_name_array(reinterpret_cast<uintptr_t>(SDK::FName::GNames))) {
        uintptr_t gname_data_addr = slide + VA_GName_Data;
        uintptr_t probe = 0;
        if (safe_read(gname_data_addr, probe) && probe != 0) {
            auto decrypt_gnames = reinterpret_cast<DecryptFn_t>(slide + VA_GName_Func);
            uintptr_t res = decrypt_gnames(gname_data_addr);

            if (is_valid_name_array(res)) {
                SDK::FName::GNames = reinterpret_cast<SDK::TNameEntryArray*>(strip_ptr(res));
            } else {
                uintptr_t inner = 0;
                if (safe_read(res, inner) && is_valid_name_array(inner)) {
                    SDK::FName::GNames = reinterpret_cast<SDK::TNameEntryArray*>(strip_ptr(inner));
                }
            }
        }
    }

    SDK::UWorld* new_world = nullptr;
    uintptr_t gworld_data_addr = slide + VA_GWorld_Data;
    uintptr_t probe_w = 0;
    if (safe_read(gworld_data_addr, probe_w) && probe_w != 0) {
        auto decrypt_gworld = reinterpret_cast<DecryptFn_t>(slide + VA_GWorld_Func);
        uintptr_t res = decrypt_gworld(gworld_data_addr);

        if (is_valid_uobject_ptr(res)) {
            new_world = reinterpret_cast<SDK::UWorld*>(strip_ptr(res));
        } else {
            uintptr_t inner = 0;
            if (safe_read(res, inner) && is_valid_uobject_ptr(inner)) {
                new_world = reinterpret_cast<SDK::UWorld*>(strip_ptr(inner));
            }
        }
    }

    if (reinterpret_cast<uintptr_t>(new_world) != g_cache_world) {
        g_cache_world = reinterpret_cast<uintptr_t>(new_world);
        g_cached_pc   = nullptr;
        reset_class_cache();
    }
    g_world = new_world;
}

template <typename WorldT>
static bool get_decrypted_actors_impl(WorldT* world, RawTArray& out_arr) {
#if USE_ACTOR_ARRAY_DECRYPT
    if constexpr (has_persistent_level<WorldT>::value) {
        if (!world || !is_valid_uobject_ptr(reinterpret_cast<uintptr_t>(world))) return false;

        uintptr_t level_addr = 0;
        if (!safe_read(reinterpret_cast<uintptr_t>(&world->PersistentLevel), level_addr) ||
            !is_valid_uobject_ptr(level_addr)) {
            return false;
        }
        level_addr = strip_ptr(level_addr);

        uintptr_t enc_arg = level_addr + OFF_LEVEL_ACTORS_ENC;
        uintptr_t probe = 0;
        if (!safe_read(enc_arg, probe) || probe == 0) return false;

        auto decrypt_actors = reinterpret_cast<DecryptFn_t>(ue_slide() + VA_ActorArray_Func);
        uintptr_t res = decrypt_actors(enc_arg);

        if (is_valid_actor_tarray(res, out_arr)) {
            return true;
        }
        uintptr_t inner = 0;
        if (safe_read(res, inner) && is_valid_actor_tarray(inner, out_arr)) {
            return true;
        }
    }
#else
    (void)world;
    (void)out_arr;
#endif
    return false;
}

static bool get_decrypted_actors(RawTArray& out_arr) {
    return get_decrypted_actors_impl(g_world, out_arr);
}

template <typename WorldT>
static SDK::APlayerController* get_local_pc_from_world_impl(WorldT* world) {
    if constexpr (has_owning_gi<WorldT>::value) {
        if (!world || !is_valid_uobject_ptr(reinterpret_cast<uintptr_t>(world))) return nullptr;

        uintptr_t gi_addr = 0;
        if (!safe_read(reinterpret_cast<uintptr_t>(&world->OwningGameInstance), gi_addr) ||
            !is_valid_uobject_ptr(gi_addr)) {
            return nullptr;
        }
        auto* gi = reinterpret_cast<SDK::UGameInstance*>(strip_ptr(gi_addr));

        if constexpr (has_local_players<SDK::UGameInstance>::value) {
            RawTArray lp_arr{};
            if (!safe_read(reinterpret_cast<uintptr_t>(&gi->LocalPlayers), lp_arr)) return nullptr;
            if (!is_valid_ptr(lp_arr.Data) || lp_arr.Count <= 0 || lp_arr.Count > 16) return nullptr;

            uintptr_t lp0_addr = 0;
            if (!safe_read(lp_arr.Data, lp0_addr) || !is_valid_uobject_ptr(lp0_addr)) return nullptr;
            auto* lp0 = reinterpret_cast<SDK::ULocalPlayer*>(strip_ptr(lp0_addr));

            if constexpr (has_player_ctrl<SDK::ULocalPlayer>::value) {
                uintptr_t pc_addr = 0;
                if (safe_read(reinterpret_cast<uintptr_t>(&lp0->PlayerController), pc_addr) &&
                    is_valid_uobject_ptr(pc_addr)) {
                    return reinterpret_cast<SDK::APlayerController*>(strip_ptr(pc_addr));
                }
            }
        }
    }
    return nullptr;
}

static SDK::APlayerController* get_local_pc_from_world(void) {
    return get_local_pc_from_world_impl(g_world);
}

template <typename CamMgrT>
static bool read_cam_mgr_pov(CamMgrT* mgr, SDK::FVector& outLoc, SDK::FRotator& outRot, float& outFov) {
    if constexpr (has_cam_cache_priv<CamMgrT>::value) {
        SDK::FMinimalViewInfo pov{};
        if (safe_read(reinterpret_cast<uintptr_t>(&mgr->CameraCachePrivate.POV), pov) &&
            std::isfinite(pov.Location.X) && std::isfinite(pov.FOV) && pov.FOV > 10.0f && pov.FOV < 170.0f) {
            outLoc = pov.Location;
            outRot = pov.Rotation;
            outFov = pov.FOV;
            return true;
        }
    }
    if constexpr (has_cam_cache<CamMgrT>::value) {
        SDK::FMinimalViewInfo pov{};
        if (safe_read(reinterpret_cast<uintptr_t>(&mgr->CameraCache.POV), pov) &&
            std::isfinite(pov.Location.X) && std::isfinite(pov.FOV) && pov.FOV > 10.0f && pov.FOV < 170.0f) {
            outLoc = pov.Location;
            outRot = pov.Rotation;
            outFov = pov.FOV;
            return true;
        }
    }
    (void)mgr;
    (void)outLoc;
    (void)outRot;
    (void)outFov;
    return false;
}

template <typename PCT>
static bool try_read_pc_camera(PCT* pc, SDK::FVector& outLoc, SDK::FRotator& outRot, float& outFov) {
    if constexpr (has_cam_mgr<PCT>::value) {
        if (pc && is_valid_uobject_ptr(reinterpret_cast<uintptr_t>(pc))) {
            uintptr_t mgr_addr = 0;
            if (safe_read(reinterpret_cast<uintptr_t>(&pc->PlayerCameraManager), mgr_addr) &&
                is_valid_uobject_ptr(mgr_addr)) {
                auto* mgr = reinterpret_cast<SDK::APlayerCameraManager*>(strip_ptr(mgr_addr));
                if (read_cam_mgr_pov(mgr, outLoc, outRot, outFov)) {
                    return true;
                }
            }
        }
    }
    (void)pc;
    (void)outLoc;
    (void)outRot;
    (void)outFov;
    return false;
}

static bool get_camera_pov(SDK::APlayerController* pc, SDK::FVector& outLoc, SDK::FRotator& outRot, float& outFov) {
    outFov = 80.0f;
    if (try_read_pc_camera(pc, outLoc, outRot, outFov)) {
        return true;
    }

    if (!pc || !is_valid_uobject_ptr(reinterpret_cast<uintptr_t>(pc))) return false;
    uintptr_t pawn_addr = 0;
    if (!safe_read(reinterpret_cast<uintptr_t>(&pc->AcknowledgedPawn), pawn_addr) ||
        !is_valid_uobject_ptr(pawn_addr)) {
        return false;
    }

    auto* pawn = reinterpret_cast<SDK::APawn*>(strip_ptr(pawn_addr));
    uintptr_t root_addr = 0;
    if (!safe_read(reinterpret_cast<uintptr_t>(&pawn->RootComponent), root_addr) ||
        !is_valid_uobject_ptr(root_addr)) {
        return false;
    }

    auto* root = reinterpret_cast<SDK::USceneComponent*>(strip_ptr(root_addr));
    if (!safe_read(reinterpret_cast<uintptr_t>(&root->RelativeLocation), outLoc)) return false;
    outLoc.Z += 65.0f;

    if (!safe_read(reinterpret_cast<uintptr_t>(&pc->ControlRotation), outRot)) {
        outRot = SDK::FRotator{};
    }
    return true;
}

// ══════════════════════════════════════════════════════════════════
// SDK Static Definitions & Core Methods
// ══════════════════════════════════════════════════════════════════
namespace SDK {

    FUObjectArray*   UObject::GUObjectArray = nullptr;
    TNameEntryArray* FName::GNames          = nullptr;

    std::string UObject::GetName() const {
        if (!FName::GNames) return "";

        int32_t idx = 0;
        if (!safe_read(reinterpret_cast<uintptr_t>(&NamePrivate.ComparisonIndex), idx)) return "";
        if (idx <= 0 || static_cast<size_t>(idx) >= FName::GNames->Num()) return "";

        uintptr_t gnames_base = reinterpret_cast<uintptr_t>(FName::GNames);
        int32_t chunk_idx  = idx / 16384;
        int32_t within_idx = idx % 16384;
        if (chunk_idx < 0 || chunk_idx >= 128) return "";

        uintptr_t chunk_ptr = 0;
        if (!safe_read(gnames_base + static_cast<uintptr_t>(chunk_idx) * sizeof(void*), chunk_ptr) ||
            !is_valid_ptr(chunk_ptr)) {
            return "";
        }

        uintptr_t entry_ptr = 0;
        if (!safe_read(chunk_ptr + static_cast<uintptr_t>(within_idx) * sizeof(void*), entry_ptr) ||
            !is_valid_ptr(entry_ptr)) {
            return "";
        }

        const auto* entry = reinterpret_cast<const FNameEntry*>(strip_ptr(entry_ptr));
        char buf[128];
        if (!safe_read_cstr(reinterpret_cast<uintptr_t>(entry->GetAnsiName()), buf, sizeof(buf))) {
            return "";
        }

        std::string name(buf);
        int32_t number = 0;
        if (safe_read(reinterpret_cast<uintptr_t>(&NamePrivate.Number), number) && number > 0) {
            name += '_' + std::to_string(number);
        }

        auto pos = name.rfind('/');
        if (pos != std::string::npos) {
            name = name.substr(pos + 1);
        }
        return name;
    }

    std::string UObject::GetFullName() const {
        std::string name;
        if (ClassPrivate != nullptr && is_valid_uobject_ptr(reinterpret_cast<uintptr_t>(ClassPrivate))) {
            std::string temp;
            int depth = 0;
            for (auto p = OuterPrivate;
                 p && depth < 16 && is_valid_uobject_ptr(reinterpret_cast<uintptr_t>(p));
                 p = p->OuterPrivate, ++depth) {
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
        int depth = 0;
        for (auto super = ClassPrivate;
             super && depth < 32 && is_valid_uobject_ptr(reinterpret_cast<uintptr_t>(super));
             super = static_cast<UClass*>(super->SuperStruct), ++depth) {
            if (super == cmp) return true;
        }
        return false;
    }

    bool FWeakObjectPtr::IsValid() const {
        if (ObjectSerialNumber == 0 || ObjectIndex < 0) return false;
        if (!UObject::GUObjectArray) return false;
        auto* item = UObject::GetGlobalObjects().GetItemByIndex(ObjectIndex);
        if (!item || !is_valid_ptr(reinterpret_cast<uintptr_t>(item))) return false;
        if (!SerialNumbersMatch(item)) return false;
        return !(item->IsUnreachable() || item->IsPendingKill());
    }

    UObject* FWeakObjectPtr::Get() const {
        if (IsValid()) {
            auto* item = UObject::GetGlobalObjects().GetItemByIndex(ObjectIndex);
            if (item && is_valid_uobject_ptr(reinterpret_cast<uintptr_t>(item->Object))) {
                return item->Object;
            }
        }
        return nullptr;
    }
}

// ══════════════════════════════════════════════════════════════════
// Public C ABI (Exported for main.mm & LuaJIT FFI)
// ══════════════════════════════════════════════════════════════════
extern "C" {

    NYX_API void sdk_set_screen_size(float width, float height) {
        if (std::isfinite(width) && std::isfinite(height) && width > 50.0f && height > 50.0f) {
            g_screen_w = width;
            g_screen_h = height;
        }
    }

    NYX_API void sdk_get_screen_size(float* outW, float* outH) {
        if (outW) *outW = g_screen_w;
        if (outH) *outH = g_screen_h;
    }

    NYX_API void sdk_init(void) {
        g_cached_pc = nullptr;
        reset_class_cache();
        refresh_globals();
    }

    NYX_API int sdk_check_ready(void) {
        refresh_globals();
        if (!SDK::UObject::GUObjectArray || !SDK::FName::GNames) return 0;
        int32_t num = SDK::UObject::GetGlobalObjects().Num();
        if (num < 100 || num > 2000000) return 0;
        return 1;
    }

    NYX_API void* sdk_get_world(void) {
        refresh_globals();
        return g_world;
    }

    NYX_API void* sdk_get_local_controller(void) {
        if (!sdk_check_ready()) {
            g_cached_pc = nullptr;
            return nullptr;
        }

        if (SDK::APlayerController* world_pc = get_local_pc_from_world()) {
            g_cached_pc = world_pc;
            return world_pc;
        }

        if (g_cached_pc && is_valid_uobject_ptr(reinterpret_cast<uintptr_t>(g_cached_pc))) {
            int32_t idx = -1;
            if (safe_read(reinterpret_cast<uintptr_t>(&g_cached_pc->InternalIndex), idx) && idx >= 0) {
                auto* item = SDK::UObject::GetGlobalObjects().GetItemByIndex(idx);
                if (item && is_valid_ptr(reinterpret_cast<uintptr_t>(item)) &&
                    item->Object == g_cached_pc &&
                    !item->IsUnreachable() && !item->IsPendingKill()) {
                    return g_cached_pc;
                }
            }
        }
        g_cached_pc = nullptr;

        auto& objs = SDK::UObject::GetGlobalObjects();
        int32_t total = objs.Num();

        for (int32_t i = 0; i < total; i++) {
            auto* item = objs.GetItemByIndex(i);
            if (!item || !is_valid_ptr(reinterpret_cast<uintptr_t>(item))) continue;
            if (item->IsUnreachable() || item->IsPendingKill()) continue;

            SDK::UObject* obj = item->Object;
            if (!is_valid_uobject_ptr(reinterpret_cast<uintptr_t>(obj))) continue;

            std::string clsName = obj->ClassPrivate->GetName();
            if (clsName == "Class") continue;
            if (clsName.find("PlayerController") == std::string::npos) continue;
            if (is_default_object(obj)) continue;

            auto* pc = static_cast<SDK::APlayerController*>(obj);
            uintptr_t pawn_addr = 0;
            if (safe_read(reinterpret_cast<uintptr_t>(&pc->AcknowledgedPawn), pawn_addr) &&
                is_valid_uobject_ptr(pawn_addr)) {
                g_cached_pc = pc;
                return pc;
            }
        }
        return nullptr;
    }

    NYX_API void* sdk_get_local_pawn(void) {
        auto* pc = static_cast<SDK::APlayerController*>(sdk_get_local_controller());
        if (!pc) return nullptr;

        uintptr_t pawn_addr = 0;
        if (safe_read(reinterpret_cast<uintptr_t>(&pc->AcknowledgedPawn), pawn_addr) &&
            is_valid_uobject_ptr(pawn_addr)) {
            return reinterpret_cast<void*>(strip_ptr(pawn_addr));
        }
        return nullptr;
    }

    NYX_API int sdk_get_all_players(void** outArray, int maxCount) {
        if (!outArray || maxCount <= 0) return 0;
        if (!sdk_check_ready()) return 0;

        int count = 0;

        RawTArray actors{};
        if (get_decrypted_actors(actors)) {
            int32_t limit = actors.Count < 4096 ? actors.Count : 4096;
            for (int32_t i = 0; i < limit && count < maxCount; i++) {
                uintptr_t actor_addr = 0;
                if (!safe_read(actors.Data + static_cast<uintptr_t>(i) * sizeof(void*), actor_addr)) continue;
                if (!is_valid_uobject_ptr(actor_addr)) continue;

                auto* obj = reinterpret_cast<SDK::UObject*>(strip_ptr(actor_addr));
                if (!is_player_class(obj->ClassPrivate)) continue;
                outArray[count++] = obj;
            }
            return count;
        }

        auto& objs = SDK::UObject::GetGlobalObjects();
        int32_t total = objs.Num();

        for (int32_t i = 0; i < total && count < maxCount; i++) {
            auto* item = objs.GetItemByIndex(i);
            if (!item || !is_valid_ptr(reinterpret_cast<uintptr_t>(item))) continue;
            if (item->IsUnreachable() || item->IsPendingKill()) continue;

            SDK::UObject* obj = item->Object;
            if (!is_valid_uobject_ptr(reinterpret_cast<uintptr_t>(obj))) continue;
            if (!is_player_class(obj->ClassPrivate)) continue;
            if (is_default_object(obj)) continue;

            outArray[count++] = obj;
        }
        return count;
    }

    NYX_API void sdk_get_actor_location(void* actor, float out[3]) {
        out[0] = out[1] = out[2] = 0.0f;
        if (!is_valid_uobject_ptr(reinterpret_cast<uintptr_t>(actor))) return;

        auto* a = static_cast<SDK::AActor*>(actor);
        uintptr_t root_addr = 0;
        if (!safe_read(reinterpret_cast<uintptr_t>(&a->RootComponent), root_addr) ||
            !is_valid_uobject_ptr(root_addr)) {
            return;
        }

        auto* root = reinterpret_cast<SDK::USceneComponent*>(strip_ptr(root_addr));
        SDK::FVector loc{};
        if (safe_read(reinterpret_cast<uintptr_t>(&root->RelativeLocation), loc) &&
            std::isfinite(loc.X) && std::isfinite(loc.Y) && std::isfinite(loc.Z)) {
            out[0] = loc.X;
            out[1] = loc.Y;
            out[2] = loc.Z;
        }
    }

    NYX_API int sdk_get_camera_pov(float locOut[3], float rotOut[3], float* fovOut) {
        if (locOut) { locOut[0] = locOut[1] = locOut[2] = 0.0f; }
        if (rotOut) { rotOut[0] = rotOut[1] = rotOut[2] = 0.0f; }
        if (fovOut) { *fovOut = 80.0f; }

        auto* pc = static_cast<SDK::APlayerController*>(sdk_get_local_controller());
        SDK::FVector  camLoc{};
        SDK::FRotator camRot{};
        float         fov = 80.0f;
        if (!get_camera_pov(pc, camLoc, camRot, fov)) return 0;

        if (locOut) { locOut[0] = camLoc.X; locOut[1] = camLoc.Y; locOut[2] = camLoc.Z; }
        if (rotOut) { rotOut[0] = camRot.Pitch; rotOut[1] = camRot.Yaw; rotOut[2] = camRot.Roll; }
        if (fovOut) { *fovOut = fov; }
        return 1;
    }

    NYX_API int sdk_world_to_screen(const float world[3], float screenOut[2]) {
        screenOut[0] = screenOut[1] = 0.0f;
        if (!world || !std::isfinite(world[0]) || !std::isfinite(world[1]) || !std::isfinite(world[2])) {
            return 0;
        }

        auto* pc = static_cast<SDK::APlayerController*>(sdk_get_local_controller());
        SDK::FVector  camLoc{};
        SDK::FRotator camRot{};
        float         fov = 80.0f;
        if (!get_camera_pov(pc, camLoc, camRot, fov)) return 0;

        const float deg2rad = static_cast<float>(M_PI / 180.0);
        float sp = std::sin(camRot.Pitch * deg2rad);
        float cp = std::cos(camRot.Pitch * deg2rad);
        float sy = std::sin(camRot.Yaw   * deg2rad);
        float cy = std::cos(camRot.Yaw   * deg2rad);
        float sr = std::sin(camRot.Roll  * deg2rad);
        float cr = std::cos(camRot.Roll  * deg2rad);

        float fwdX = cp * cy,                       fwdY = cp * sy,                       fwdZ = sp;
        float rgtX = sr * sp * cy - cr * sy,        rgtY = sr * sp * sy + cr * cy,        rgtZ = -sr * cp;
        float upX  = -(cr * sp * cy + sr * sy),     upY  = cy * sr - cr * sp * sy,        upZ  = cr * cp;

        float dx = world[0] - camLoc.X;
        float dy = world[1] - camLoc.Y;
        float dz = world[2] - camLoc.Z;

        float tx = dx * rgtX + dy * rgtY + dz * rgtZ;
        float ty = dx * upX  + dy * upY  + dz * upZ;
        float tz = dx * fwdX + dy * fwdY + dz * fwdZ;

        if (tz < 1.0f) return 0;

        float halfW = g_screen_w * 0.5f;
        float halfH = g_screen_h * 0.5f;
        float tanHalfFov = std::tan((fov * 0.5f) * deg2rad);
        if (tanHalfFov <= 0.001f) tanHalfFov = 0.839f;

        float sx    = halfW + tx * (halfW / tanHalfFov) / tz;
        float sy_px = halfH - ty * (halfW / tanHalfFov) / tz;

        screenOut[0] = sx;
        screenOut[1] = sy_px;

        return (sx >= -100.0f && sx <= g_screen_w + 100.0f &&
                sy_px >= -100.0f && sy_px <= g_screen_h + 100.0f) ? 1 : 0;
    }

    NYX_API void sdk_get_actor_name(void* actor, char* outBuf, int bufSize) {
        if (!outBuf || bufSize <= 0) return;
        outBuf[0] = '\0';
        if (!is_valid_uobject_ptr(reinterpret_cast<uintptr_t>(actor))) return;

        std::string name = static_cast<SDK::UObject*>(actor)->GetName();
        if (!name.empty()) {
            std::strncpy(outBuf, name.c_str(), static_cast<size_t>(bufSize - 1));
            outBuf[bufSize - 1] = '\0';
        }
    }

    NYX_API void sdk_get_control_rotation(void* pawn, float out[3]) {
        out[0] = out[1] = out[2] = 0.0f;
        if (auto* pc = static_cast<SDK::APlayerController*>(sdk_get_local_controller())) {
            SDK::FRotator rot{};
            if (safe_read(reinterpret_cast<uintptr_t>(&pc->ControlRotation), rot) &&
                std::isfinite(rot.Pitch) && std::isfinite(rot.Yaw) && std::isfinite(rot.Roll)) {
                out[0] = rot.Pitch;
                out[1] = rot.Yaw;
                out[2] = rot.Roll;
                return;
            }
        }
        if (!is_valid_uobject_ptr(reinterpret_cast<uintptr_t>(pawn))) return;
        auto* p = static_cast<SDK::APawn*>(pawn);
        uintptr_t ctrl_addr = 0;
        if (!safe_read(reinterpret_cast<uintptr_t>(&p->Controller), ctrl_addr) ||
            !is_valid_uobject_ptr(ctrl_addr)) {
            return;
        }
        auto* ctrl = reinterpret_cast<SDK::AController*>(strip_ptr(ctrl_addr));
        SDK::FRotator rot{};
        if (safe_read(reinterpret_cast<uintptr_t>(&ctrl->ControlRotation), rot) &&
            std::isfinite(rot.Pitch) && std::isfinite(rot.Yaw) && std::isfinite(rot.Roll)) {
            out[0] = rot.Pitch;
            out[1] = rot.Yaw;
            out[2] = rot.Roll;
        }
    }

    NYX_API void sdk_set_control_rotation(void* pawn, float pitch, float yaw, float roll) {
        if (!std::isfinite(pitch) || !std::isfinite(yaw) || !std::isfinite(roll)) return;

        if (auto* pc = static_cast<SDK::APlayerController*>(sdk_get_local_controller())) {
            pc->ControlRotation.Pitch = pitch;
            pc->ControlRotation.Yaw   = yaw;
            pc->ControlRotation.Roll  = roll;
        }

        if (!is_valid_uobject_ptr(reinterpret_cast<uintptr_t>(pawn))) return;
        auto* p = static_cast<SDK::APawn*>(pawn);
        uintptr_t ctrl_addr = 0;
        if (!safe_read(reinterpret_cast<uintptr_t>(&p->Controller), ctrl_addr) ||
            !is_valid_uobject_ptr(ctrl_addr)) {
            return;
        }
        auto* ctrl = reinterpret_cast<SDK::AController*>(strip_ptr(ctrl_addr));
        ctrl->ControlRotation.Pitch = pitch;
        ctrl->ControlRotation.Yaw   = yaw;
        ctrl->ControlRotation.Roll  = roll;
    }

    NYX_API void* sdk_get_player_state(void* pawn) {
        if (!is_valid_uobject_ptr(reinterpret_cast<uintptr_t>(pawn))) return nullptr;
        auto* p = static_cast<SDK::APawn*>(pawn);
        uintptr_t ps_addr = 0;
        if (safe_read(reinterpret_cast<uintptr_t>(&p->PlayerState), ps_addr) &&
            is_valid_uobject_ptr(ps_addr)) {
            return reinterpret_cast<void*>(strip_ptr(ps_addr));
        }
        return nullptr;
    }

    NYX_API int sdk_is_alive(void* pawn) {
        if (!is_valid_uobject_ptr(reinterpret_cast<uintptr_t>(pawn))) return 0;
        int32_t idx = -1;
        if (!safe_read(reinterpret_cast<uintptr_t>(&static_cast<SDK::UObject*>(pawn)->InternalIndex), idx) ||
            idx < 0 || !SDK::UObject::GUObjectArray) {
            return 0;
        }
        auto* item = SDK::UObject::GetGlobalObjects().GetItemByIndex(idx);
        if (!item || !is_valid_ptr(reinterpret_cast<uintptr_t>(item))) return 0;
        if (item->IsUnreachable() || item->IsPendingKill()) return 0;
        return 1;
    }

} // extern "C"
