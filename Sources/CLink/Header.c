#include "CLink.h"
#include <openssl/evp.h>
#include <string.h>

// Only the first two sectors are needed for the fixed-key signature check.
int sd_read_signed_header(const uint8_t key[32], const uint8_t input[1024], uint8_t output[1024]) {
    EVP_CIPHER_CTX *ctx = EVP_CIPHER_CTX_new();
    if (!ctx) return 0;
    int ok = 1;
    for (int i = 0; i < 2; ++i) {
        uint8_t tweak[16] = {0}, sector[512 + EVP_MAX_BLOCK_LENGTH];
        tweak[15] = (uint8_t)i;
        int count = 0, tail = 0;
        if (EVP_DecryptInit_ex(ctx, EVP_aes_128_xts(), NULL, key, tweak) != 1 ||
            EVP_DecryptUpdate(ctx, sector, &count, input + i * 512, 512) != 1 ||
            EVP_DecryptFinal_ex(ctx, sector + count, &tail) != 1 || count + tail != 512) {
            ok = 0;
            break;
        }
        memcpy(output + i * 512, sector, 512);
    }
    EVP_CIPHER_CTX_free(ctx);
    return ok;
}
