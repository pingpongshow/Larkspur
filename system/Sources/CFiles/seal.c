// What checks a signed app: hashes of its files and signatures, with OpenSSL's libcrypto.
#include "seal.h"
#include <errno.h>
#include <fcntl.h>
#include <stdio.h>
#include <unistd.h>
#include <openssl/evp.h>
#include <openssl/pem.h>

int cf_sha256_file(const char *path, unsigned char out[32]) {
    // A link put in place of a file is no file of the app.
    int fd = open(path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC);
    if (fd < 0) return -1;
    EVP_MD_CTX *ctx = EVP_MD_CTX_new();
    int good = ctx && EVP_DigestInit_ex(ctx, EVP_sha256(), NULL) == 1;
    static __thread unsigned char buffer[1 << 16];
    ssize_t n;
    while (good && (n = read(fd, buffer, sizeof buffer)) != 0) {
        if (n < 0) { if (errno == EINTR) continue; good = 0; break; }
        good = EVP_DigestUpdate(ctx, buffer, (size_t)n) == 1;
    }
    unsigned int size = 0;
    good = good && EVP_DigestFinal_ex(ctx, out, &size) == 1 && size == 32;
    EVP_MD_CTX_free(ctx);
    close(fd);
    if (!good) { errno = errno ? errno : EIO; return -1; }
    return 0;
}

static int verify(EVP_PKEY *key, const void *message, size_t size, const unsigned char *signature, size_t signature_size) {
    if (!key) return 0;
    EVP_MD_CTX *ctx = EVP_MD_CTX_new();
    // Ed25519 signs the message itself, without a separate digest.
    int good = ctx && EVP_DigestVerifyInit(ctx, NULL, NULL, NULL, key) == 1 &&
               EVP_DigestVerify(ctx, signature, signature_size, message, size) == 1;
    EVP_MD_CTX_free(ctx);
    return good;
}

int cf_ed25519_verify(const unsigned char key[32], const void *message, size_t size, const unsigned char *signature, size_t signature_size) {
    EVP_PKEY *k = EVP_PKEY_new_raw_public_key(EVP_PKEY_ED25519, NULL, key, 32);
    int good = verify(k, message, size, signature, signature_size);
    EVP_PKEY_free(k);
    return good;
}

int cf_ed25519_verify_pem(const char *key_path, const void *message, size_t size, const unsigned char *signature, size_t signature_size) {
    FILE *f = fopen(key_path, "re");
    if (!f) return 0;
    EVP_PKEY *k = PEM_read_PUBKEY(f, NULL, NULL, NULL);
    fclose(f);
    // Only a key of this kind; another would be a mistake, or an attack.
    int good = k && EVP_PKEY_get_id(k) == EVP_PKEY_ED25519 && verify(k, message, size, signature, signature_size);
    EVP_PKEY_free(k);
    return good;
}
