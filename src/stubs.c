// stubs.c — minimal stubs required by Lua compilation
// Specifically: loslib.c references system(), which iOS libSystem
// doesn't export the same way. We provide our own.

int nyx_no_system(const char* cmd) {
    (void)cmd;
    return -1;
}
