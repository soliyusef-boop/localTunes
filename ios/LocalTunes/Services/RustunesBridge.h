#ifndef RUSTUNES_BRIDGE_H
#define RUSTUNES_BRIDGE_H

#ifdef __cplusplus
extern "C" {
#endif

char *lt_rustunes_check(
    const char *pairing_dir,
    const char *state_dir,
    const char *udid,
    const char *loopback_ip
);

char *lt_rustunes_sync_push(
    const char *pairing_dir,
    const char *source_dir,
    const char *state_dir,
    const char *udid,
    const char *loopback_ip
);

void lt_rustunes_free_string(char *s);

#ifdef __cplusplus
}
#endif

#endif
