#ifndef MUSHA_C2PA_H
#define MUSHA_C2PA_H
#include <stddef.h>
#include <stdint.h>
#ifdef __cplusplus
extern "C" {
#endif
char *musha_c2pa_verify(const uint8_t *bytes, size_t len, const char *mime);
char *musha_c2pa_verify_online(const uint8_t *bytes, size_t len, const char *mime);
void musha_c2pa_free(char *result);

enum musha_preview_kind {
    MUSHA_PREVIEW_TIFF = 1,
    MUSHA_PREVIEW_PSD = 2,
    MUSHA_PREVIEW_AVIF = 3
};
uint8_t *musha_preview_decode(const uint8_t *bytes, size_t len, uint32_t kind,
                              uint64_t max_pixels, size_t *out_len);
void musha_preview_free(uint8_t *data, size_t len);
#ifdef __cplusplus
}
#endif
#endif
