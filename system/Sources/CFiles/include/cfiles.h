// System calls for files that Swift's own module for Linux leaves out. All
// return what the system does, with the reason for a failure in errno.
#pragma once
#include "lock.h"
#include "seal.h"
#include <stddef.h>
#include <sys/types.h>

/// When a file was made, in seconds since 1970, or 0 if the disk does not keep it.
long long cf_created(const char *path);
/// Fails with EEXIST if something has the new name.
int cf_rename_new(const char *from, const char *to);
/// Lets the disk share the blocks of both files until one of them changes.
int cf_clone(int target, int source);
ssize_t cf_copy_range(int source, int target, size_t length);

/// Waits until everything on the disk of this file or folder is really written.
int cf_sync_disk(const char *path);

ssize_t cf_attribute(const char *path, const char *name, void *value, size_t size, int follow);
int cf_set_attribute(const char *path, const char *name, const void *value, size_t size);
int cf_remove_attribute(const char *path, const char *name);
/// Copies the attributes that users and apps set. `from` may be a link.
void cf_copy_attributes(const char *from, int target);

/// Turns a password into what the system keeps of it, in the way it prefers.
/// Returns 0, or -1 if it cannot.
int cf_hash_password(const char *password, char *out, size_t size);

/// A file that is only in memory, for other programs to write into.
int cf_memory_file(void);
