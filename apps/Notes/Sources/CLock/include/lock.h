// Locked notes: a key made from a password, and AES-256-GCM, with OpenSSL's libcrypto.
#pragma once
#include <stddef.h>

/* Fills `out` with random bytes. Returns 0 if it could. */
int nl_random(unsigned char *out, size_t n);
/* A key of 32 bytes from a password, with PBKDF2 and SHA-256. Returns 0 if it could. */
int nl_derive(const char *password, size_t password_length, const unsigned char *salt, size_t salt_length, int rounds, unsigned char key[32]);
/* Writes 12 bytes of nonce, the text sealed, and 16 bytes of tag: n + 28 bytes in all. Returns 0 if it could. */
int nl_seal(const unsigned char key[32], const unsigned char *plain, size_t n, unsigned char *out);
/* The other way: `sealed` is n bytes long, and `out` gets n - 28. Returns 0 only if the key was right and nothing was changed. */
int nl_open(const unsigned char key[32], const unsigned char *sealed, size_t n, unsigned char *out);
