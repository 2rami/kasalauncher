#ifndef KASALAUNCHER_H
#define KASALAUNCHER_H

#ifdef __cplusplus
extern "C" {
#endif

typedef struct kl_engine kl_engine;

/* options_json: {"apps_dir": "...", "cache_dir": "...", "home": "..."} */
kl_engine *kl_create(const char *options_json);
void kl_destroy(kl_engine *engine);
void kl_refresh(kl_engine *engine);
int kl_install(kl_engine *engine, const char *app_id);
int kl_install_all(kl_engine *engine);
/* Free the returned string with kl_free. */
char *kl_state_json(kl_engine *engine);
void kl_free(char *text);

#ifdef __cplusplus
}
#endif

#endif
