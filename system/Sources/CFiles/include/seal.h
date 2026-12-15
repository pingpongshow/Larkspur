// What checks a signed app. See AppSeal.swift.
#pragma once
#include <stddef.h>

/// SHA-256 of a file, not of a link. 0, or -1 with errno.
int cf_sha256_file(const char *path, unsigned char out[32]);
/// 1 if `signature` is that of `message` by the Ed25519 key, raw or in a PEM file of its public half.
int cf_ed25519_verify(const unsigned char key[32], const void *message, size_t size, const unsigned char *signature, size_t signature_size);
int cf_ed25519_verify_pem(const char *key_path, const void *message, size_t size, const unsigned char *signature, size_t signature_size);
