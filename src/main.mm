// src/main.mm — Jailed (No-Jailbreak) iOS arm64 Lua Runner + SDK Bootstrap
#import <Foundation/Foundation.h>
#include <cstddef>
#include <cstdint>
#include <cstring>
#include <dlfcn.h>
#include <mach-o/dyld.h>
#include <mach-o/loader.h>
#include <mach-o/nlist.h>
#include <mach/mach.h>
#include <mutex>
#include <string>
#include <vector>

#ifndef SEG_DATA_CONST
#define SEG_DATA_CONST "__DATA_CONST"
#endif

extern "C" {
    void  sdk_init(void);
    int   sdk_check_ready(void);
    void* sdk_get_world(void);
    void* sdk_get_local_controller(void);
    void* sdk_get_local_pawn(void);
    int   sdk_get_all_players(void** outArray, int maxCount);
    void  sdk_get_actor_location(void* actor, float out[3]);
    int   sdk_get_camera_pov(float locOut[3], float rotOut[3], float* fovOut);
    int   sdk_world_to_screen(const float world[3], float screenOut[2]);
    void  sdk_get_actor_name(void* actor, char* outBuf, int bufSize);
    void  sdk_get_control_rotation(void* pawn, float out[3]);
    void  sdk_set_control_rotation(void* pawn, float pitch, float yaw, float roll);
    void* sdk_get_player_state(void* pawn);
    int   sdk_is_alive(void* pawn);
    void  sdk_set_screen_size(float width, float height);
    void  sdk_get_screen_size(float* outW, float* outH);
}

// ══════════════════════════════════════════════════════════════════
// Built-in Jailed-Safe Mach-O Symbol Rebinder (fishhook for arm64)
// ══════════════════════════════════════════════════════════════════
struct NyxRebinding {
    const char* name;
    void*       replacement;
    void**      replaced;
};

static std::vector<NyxRebinding> g_rebindings;
static std::mutex                g_rebind_mutex;

static void perform_rebinding_with_section(
    const section_64* section,
    intptr_t slide,
    const nlist_64* symtab,
    const char* strtab,
    const uint32_t* indirect_symtab
) {
    const bool is_data_const = (std::strcmp(section->segname, SEG_DATA_CONST) == 0);
    const uint32_t* indirect_symbol_indices = indirect_symtab + section->reserved1;
    void** indirect_symbol_bindings = reinterpret_cast<void**>(
        static_cast<uintptr_t>(slide) + section->addr
    );

    vm_prot_t restore_prot = VM_PROT_READ;
    bool made_writable = false;

    if (is_data_const) {
        kern_return_t kr = vm_protect(
            mach_task_self(),
            reinterpret_cast<vm_address_t>(indirect_symbol_bindings),
            static_cast<vm_size_t>(section->size),
            false,
            VM_PROT_READ | VM_PROT_WRITE | VM_PROT_COPY
        );
        made_writable = (kr == KERN_SUCCESS);
    }

    const size_t count = section->size / sizeof(void*);
    for (size_t i = 0; i < count; ++i) {
        uint32_t symtab_index = indirect_symbol_indices[i];
        if (symtab_index == INDIRECT_SYMBOL_ABS ||
            symtab_index == INDIRECT_SYMBOL_LOCAL ||
            symtab_index == (INDIRECT_SYMBOL_LOCAL | INDIRECT_SYMBOL_ABS)) {
            continue;
        }

        uint32_t strtab_offset = symtab[symtab_index].n_un.n_strx;
        const char* symbol_name = strtab + strtab_offset;
        if (!symbol_name || symbol_name[0] == '\0') continue;

        for (auto& reb : g_rebindings) {
            if (std::strcmp(symbol_name + 1, reb.name) == 0) {
                if (indirect_symbol_bindings[i] != reb.replacement) {
                    if (reb.replaced && *reb.replaced == nullptr) {
                        *reb.replaced = indirect_symbol_bindings[i];
                    }
                    if (!is_data_const || made_writable) {
                        indirect_symbol_bindings[i] = reb.replacement;
                    }
                }
                break;
            }
        }
    }

    if (is_data_const && made_writable) {
        vm_protect(
            mach_task_self(),
            reinterpret_cast<vm_address_t>(indirect_symbol_bindings),
            static_cast<vm_size_t>(section->size),
            false,
            restore_prot
        );
    }
}

static void rebind_symbols_for_image(const mach_header* header, intptr_t slide) {
    if (!header || header->magic != MH_MAGIC_64) return;

    const auto* header64 = reinterpret_cast<const mach_header_64*>(header);
    uintptr_t cur = reinterpret_cast<uintptr_t>(header64) + sizeof(mach_header_64);

    const segment_command_64* linkedit_seg = nullptr;
    const symtab_command*     symtab_cmd   = nullptr;
    const dysymtab_command*   dysymtab_cmd = nullptr;

    for (uint32_t i = 0; i < header64->ncmds; ++i) {
        const auto* cmd = reinterpret_cast<const load_command*>(cur);
        if (cmd->cmd == LC_SEGMENT_64) {
            const auto* seg = reinterpret_cast<const segment_command_64*>(cur);
            if (std::strcmp(seg->segname, SEG_LINKEDIT) == 0) {
                linkedit_seg = seg;
            }
        } else if (cmd->cmd == LC_SYMTAB) {
            symtab_cmd = reinterpret_cast<const symtab_command*>(cur);
        } else if (cmd->cmd == LC_DYSYMTAB) {
            dysymtab_cmd = reinterpret_cast<const dysymtab_command*>(cur);
        }
        cur += cmd->cmdsize;
    }

    if (!linkedit_seg || !symtab_cmd || !dysymtab_cmd || dysymtab_cmd->nindirectsyms == 0) {
        return;
    }

    uintptr_t linkedit_base = static_cast<uintptr_t>(slide) + linkedit_seg->vmaddr - linkedit_seg->fileoff;
    const auto* symtab = reinterpret_cast<const nlist_64*>(linkedit_base + symtab_cmd->symoff);
    const char* strtab = reinterpret_cast<const char*>(linkedit_base + symtab_cmd->stroff);
    const auto* indirect_symtab = reinterpret_cast<const uint32_t*>(linkedit_base + dysymtab_cmd->indirectsymoff);

    cur = reinterpret_cast<uintptr_t>(header64) + sizeof(mach_header_64);
    for (uint32_t i = 0; i < header64->ncmds; ++i) {
        const auto* cmd = reinterpret_cast<const load_command*>(cur);
        if (cmd->cmd == LC_SEGMENT_64) {
            const auto* seg = reinterpret_cast<const segment_command_64*>(cur);
            if (std::strcmp(seg->segname, SEG_DATA) == 0 ||
                std::strcmp(seg->segname, SEG_DATA_CONST) == 0) {
                const auto* sections = reinterpret_cast<const section_64*>(cur + sizeof(segment_command_64));
                for (uint32_t j = 0; j < seg->nsects; ++j) {
                    uint32_t type = sections[j].flags & SECTION_TYPE;
                    if (type == S_LAZY_SYMBOL_POINTERS || type == S_NON_LAZY_SYMBOL_POINTERS) {
                        perform_rebinding_with_section(&sections[j], slide, symtab, strtab, indirect_symtab);
                    }
                }
            }
        }
        cur += cmd->cmdsize;
    }
}

static void on_dyld_image_added(const mach_header* mh, intptr_t slide) {
    std::lock_guard<std::mutex> lock(g_rebind_mutex);
    rebind_symbols_for_image(mh, slide);
}

// ══════════════════════════════════════════════════════════════════
// Lua 5.1 / LuaJIT / slua ABI Declarations
// ══════════════════════════════════════════════════════════════════
struct lua_State;

typedef int (*luaL_loadbuffer_t)(lua_State* L, const char* buff, size_t sz, const char* name);
typedef int (*luaL_loadbufferx_t)(lua_State* L, const char* buff, size_t sz, const char* name, const char* mode);
typedef int (*lua_pcall_t)(lua_State* L, int nargs, int nresults, int errfunc);
typedef void (*lua_settop_t)(lua_State* L, int idx);

static luaL_loadbuffer_t  orig_luaL_loadbuffer  = nullptr;
static luaL_loadbufferx_t orig_luaL_loadbufferx = nullptr;
static lua_pcall_t        fn_lua_pcall          = nullptr;
static lua_settop_t       fn_lua_settop         = nullptr;

static std::mutex  g_lua_mutex;
static bool        g_script_injected = false;
static std::string g_cached_script;

// Auto-populated from script.lua during GitHub Actions build
static const char* kEmbeddedLuaScript = R"NYX_LUA(
-- AUTO-SYNCED FROM script.lua AT BUILD TIME
)NYX_LUA";

// ══════════════════════════════════════════════════════════════════
// Script Loader & Jailed Lua Hooks
// ══════════════════════════════════════════════════════════════════
static const std::string& get_active_lua_script(void) {
    if (!g_cached_script.empty()) {
        return g_cached_script;
    }

    @autoreleasepool {
        NSString* docsDir = [NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES) firstObject];
        NSArray<NSString*>* candidates = @[ @"script.lua", @"script_2.lua" ];
        for (NSString* fname in candidates) {
            NSString* externalPath = [docsDir stringByAppendingPathComponent:fname];
            if ([[NSFileManager defaultManager] fileExistsAtPath:externalPath]) {
                NSData* data = [NSData dataWithContentsOfFile:externalPath];
                if (data && data.length > 0) {
                    g_cached_script.assign(static_cast<const char*>(data.bytes), data.length);
                    return g_cached_script;
                }
            }
        }
    }

    g_cached_script = kEmbeddedLuaScript;
    return g_cached_script;
}

static inline bool is_target_chunk(const char* name) {
    return name && (std::strstr(name, "BRPlayerCharacterBase") != nullptr);
}

static inline bool is_gamelua_chunk(const char* name) {
    return name && (std::strstr(name, "GameLua") != nullptr || std::strstr(name, "GameplayData") != nullptr);
}

static int hooked_luaL_loadbuffer(lua_State* L, const char* buff, size_t sz, const char* name) {
    if (!orig_luaL_loadbuffer) {
        orig_luaL_loadbuffer = reinterpret_cast<luaL_loadbuffer_t>(dlsym(RTLD_NEXT, "luaL_loadbuffer"));
        if (!orig_luaL_loadbuffer) return -1;
    }

    if (L && is_target_chunk(name)) {
        std::lock_guard<std::mutex> lock(g_lua_mutex);
        const std::string& full_script = get_active_lua_script();
        g_script_injected = true;
        return orig_luaL_loadbuffer(L, full_script.data(), full_script.size(), name);
    }

    int ret = orig_luaL_loadbuffer(L, buff, sz, name);

    if (L && !g_script_injected && is_gamelua_chunk(name) && fn_lua_pcall) {
        std::lock_guard<std::mutex> lock(g_lua_mutex);
        if (!g_script_injected) {
            const std::string& full_script = get_active_lua_script();
            if (orig_luaL_loadbuffer(L, full_script.data(), full_script.size(), "@BRPlayerCharacterBase.lua") == 0) {
                if (fn_lua_pcall(L, 0, 1, 0) == 0) {
                    g_script_injected = true;
                }
                if (fn_lua_settop) fn_lua_settop(L, -2);
            }
        }
    }
    return ret;
}

static int hooked_luaL_loadbufferx(lua_State* L, const char* buff, size_t sz, const char* name, const char* mode) {
    if (!orig_luaL_loadbufferx) {
        orig_luaL_loadbufferx = reinterpret_cast<luaL_loadbufferx_t>(dlsym(RTLD_NEXT, "luaL_loadbufferx"));
        if (!orig_luaL_loadbufferx) return -1;
    }

    if (L && is_target_chunk(name)) {
        std::lock_guard<std::mutex> lock(g_lua_mutex);
        const std::string& full_script = get_active_lua_script();
        g_script_injected = true;
        return orig_luaL_loadbufferx(L, full_script.data(), full_script.size(), name, mode);
    }

    int ret = orig_luaL_loadbufferx(L, buff, sz, name, mode);

    if (L && !g_script_injected && is_gamelua_chunk(name) && fn_lua_pcall) {
        std::lock_guard<std::mutex> lock(g_lua_mutex);
        if (!g_script_injected) {
            const std::string& full_script = get_active_lua_script();
            if (orig_luaL_loadbufferx(L, full_script.data(), full_script.size(), "@BRPlayerCharacterBase.lua", mode) == 0) {
                if (fn_lua_pcall(L, 0, 1, 0) == 0) {
                    g_script_injected = true;
                }
                if (fn_lua_settop) fn_lua_settop(L, -2);
            }
        }
    }
    return ret;
}

static void install_jailed_lua_hooks(void) {
    fn_lua_pcall  = reinterpret_cast<lua_pcall_t>(dlsym(RTLD_DEFAULT, "lua_pcall"));
    fn_lua_settop = reinterpret_cast<lua_settop_t>(dlsym(RTLD_DEFAULT, "lua_settop"));

    {
        std::lock_guard<std::mutex> lock(g_rebind_mutex);
        g_rebindings.push_back({
            "luaL_loadbufferx",
            reinterpret_cast<void*>(hooked_luaL_loadbufferx),
            reinterpret_cast<void**>(&orig_luaL_loadbufferx)
        });
        g_rebindings.push_back({
            "luaL_loadbuffer",
            reinterpret_cast<void*>(hooked_luaL_loadbuffer),
            reinterpret_cast<void**>(&orig_luaL_loadbuffer)
        });
    }

    _dyld_register_func_for_add_image(on_dyld_image_added);
}

__attribute__((constructor))
static void nyx_runtime_entry(void) {
    sdk_init();
    install_jailed_lua_hooks();
}
