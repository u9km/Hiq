#pragma once

#ifdef __cplusplus
extern "C" {
#endif

// Initialize logging — call once from constructor
void NyxLogInit(void);

// Set webhook URL to POST logs to (e.g. https://webhook.site/UUID)
// Pass NULL to disable webhook
void NyxLogSetWebhook(const char* url);

// Main log function — variadic like printf
void NyxLog(const char* fmt, ...);

// Show/hide on-screen log overlay
void NyxLogSetOverlayVisible(int visible);

#ifdef __cplusplus
}
#endif
