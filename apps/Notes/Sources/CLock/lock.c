// Locked notes: a key made from a password, and AES-256-GCM, with OpenSSL's libcrypto.
#include "lock.h"
#include <openssl/evp.h>
#include <openssl/rand.h>

int nl_random(unsigned char *out, size_t n) { return RAND_bytes(out, (int)n) == 1 ? 0 : -1; }

int nl_derive(const char *password, size_t password_length, const unsigned char *salt, size_t salt_length, int rounds, unsigned char key[32]) {
    return PKCS5_PBKDF2_HMAC(password, (int)password_length, salt, (int)salt_length, rounds, EVP_sha256(), 32, key) == 1 ? 0 : -1;
}

int nl_seal(const unsigned char key[32], const unsigned char *plain, size_t n, unsigned char *out) {
    if (nl_random(out, 12) != 0) return -1;
    EVP_CIPHER_CTX *ctx = EVP_CIPHER_CTX_new();
    int len = 0, good = ctx != NULL
        && EVP_EncryptInit_ex(ctx, EVP_aes_256_gcm(), NULL, NULL, NULL) == 1
        && EVP_CIPHER_CTX_ctrl(ctx, EVP_CTRL_GCM_SET_IVLEN, 12, NULL) == 1
        && EVP_EncryptInit_ex(ctx, NULL, NULL, key, out) == 1
        && (n == 0 || EVP_EncryptUpdate(ctx, out + 12, &len, plain, (int)n) == 1)
        && EVP_EncryptFinal_ex(ctx, out + 12 + len, &len) == 1
        && EVP_CIPHER_CTX_ctrl(ctx, EVP_CTRL_GCM_GET_TAG, 16, out + 12 + n) == 1;
    EVP_CIPHER_CTX_free(ctx);
    return good ? 0 : -1;
}

int nl_open(const unsigned char key[32], const unsigned char *sealed, size_t n, unsigned char *out) {
    if (n < 28) return -1;
    size_t length = n - 28;
    EVP_CIPHER_CTX *ctx = EVP_CIPHER_CTX_new();
    int len = 0, good = ctx != NULL
        && EVP_DecryptInit_ex(ctx, EVP_aes_256_gcm(), NULL, NULL, NULL) == 1
        && EVP_CIPHER_CTX_ctrl(ctx, EVP_CTRL_GCM_SET_IVLEN, 12, NULL) == 1
        && EVP_DecryptInit_ex(ctx, NULL, NULL, key, sealed) == 1
        && (length == 0 || EVP_DecryptUpdate(ctx, out, &len, sealed + 12, (int)length) == 1)
        && EVP_CIPHER_CTX_ctrl(ctx, EVP_CTRL_GCM_SET_TAG, 16, (void *)(sealed + 12 + length)) == 1
        && EVP_DecryptFinal_ex(ctx, out + len, &len) == 1;
    EVP_CIPHER_CTX_free(ctx);
    return good ? 0 : -1;
}
