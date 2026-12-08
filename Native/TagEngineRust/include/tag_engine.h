#ifndef TAG_ENGINE_H
#define TAG_ENGINE_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/// Artwork mutation modes matching Musicolet's Tag2Activity state machine.
enum TagEngineArtworkAction {
    TAG_ENGINE_ARTWORK_UNCHANGED = 0,
    TAG_ENGINE_ARTWORK_REPLACE = 1,
    TAG_ENGINE_ARTWORK_REMOVE = 2
};

/// Reads tags & audio metadata from the file at `path`.
/// Returns a newly allocated UTF-8 JSON string (caller must free with `tag_engine_free_string`):
///   {"ok": true, "tags": {...}}  or  {"ok": false, "error": "..."}
char *tag_engine_read_json(const char *path);

/// Reads the primary embedded artwork bytes from the file at `path`.
/// Returns NULL if no artwork exists or on error (sets `*out_len = 0`).
/// Caller must free non-NULL pointer with `tag_engine_free_bytes(ptr, out_len)`.
uint8_t *tag_engine_read_artwork(const char *path, size_t *out_len);

/// Applies a JSON patch of tag changes (and optional artwork mutation) to `path`.
/// In `patch_json`, omitted/null fields are left untouched; empty string "" deletes the field;
/// non-empty string replaces the field.
/// Returns a newly allocated UTF-8 JSON string (caller must free with `tag_engine_free_string`):
///   {"ok": true}  or  {"ok": false, "error": "..."}
char *tag_engine_write_json(
    const char *path,
    const char *patch_json,
    const uint8_t *artwork_bytes,
    size_t artwork_len,
    int32_t artwork_action
);

/// Frees a string returned by `tag_engine_read_json` or `tag_engine_write_json`.
void tag_engine_free_string(char *ptr);

/// Frees a byte buffer returned by `tag_engine_read_artwork`.
void tag_engine_free_bytes(uint8_t *ptr, size_t len);

#ifdef __cplusplus
}
#endif

#endif /* TAG_ENGINE_H */
