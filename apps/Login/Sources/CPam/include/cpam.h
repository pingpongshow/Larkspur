#pragma once
#include <stddef.h>

// Asks the system's sign-in rules whether this is the user's password. Takes a
// while, longer if it is wrong. Returns 0 if it is right, and otherwise 1, with
// what the rules have to say about it in `message`, which may stay empty.
// 2 means that they cannot be asked.
int cp_check(const char *service, const char *user, const char *password, char *message, size_t size);

/// Other apps of the same user can't look into this process any more, and it leaves nothing behind when it fails.
void cp_keep_private(void);
