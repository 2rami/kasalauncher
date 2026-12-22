#ifndef KASALAUNCHER_H
#define KASALAUNCHER_H

#ifdef __cplusplus
extern "C" {
#endif

typedef struct kl_engine kl_engine;

/* options_json: {"apps_dir", "cache_dir", "config_dir", "home", "gateway"} */
kl_engine *kl_create(const char *options_json);
void kl_destroy(kl_engine *engine);
void kl_refresh(kl_engine *engine);
int kl_install(kl_engine *engine, const char *app_id);
int kl_set_channel(kl_engine *engine, const char *app_id, const char *channel);
int kl_install_all(kl_engine *engine);
/* provider: "google" or "github". Opens the system browser. */
int kl_login(kl_engine *engine, const char *provider);
void kl_cancel_login(kl_engine *engine);
void kl_logout(kl_engine *engine);
/* app_id NULL means every update on that device. */
int kl_remote_install(kl_engine *engine, const char *device_id, const char *app_id);
int kl_install_everywhere(kl_engine *engine);
/* Opens the settings window of a running (or just launched) Kasaterm. */
void kl_kasaterm_settings(kl_engine *engine);
/* Free the returned string with kl_free. */
char *kl_state_json(kl_engine *engine);
void kl_free(char *text);
/* Brand JSON (name, colors, copy) baked into the build. Static; do not free. */
const char *kl_brand_json(void);

#ifdef __cplusplus
}
#endif

#endif
