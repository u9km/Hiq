// src/stubs.c — Hardened iOS Sandbox & Lua 5.4 runtime stubs
#include <stdio.h>
#include <stddef.h>

#ifdef __cplusplus
extern "C" {
#endif

// Intercepts os.execute() when compiled with -Dsystem=nyx_no_system
int nyx_no_system(const char* cmd) {
    (void)cmd;
    return -1;
}

// Intercepts io.popen() when compiled with -Dpopen=nyx_no_popen
FILE* nyx_no_popen(const char* cmd, const char* mode) {
    (void)cmd;
    (void)mode;
    return NULL;
}

int nyx_no_pclose(FILE* stream) {
    (void)stream;
    return -1;
}

#ifdef __cplusplus
}
#endif
