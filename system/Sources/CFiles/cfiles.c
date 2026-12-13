#define _GNU_SOURCE
#include <crypt.h>
#include "cfiles.h"
#include <fcntl.h>
#include <linux/fs.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>
#include <sys/stat.h>
#include <sys/mman.h>
#include <sys/xattr.h>
#include <unistd.h>

long long cf_created(const char *path) {
    struct statx info;
    return statx(AT_FDCWD, path, 0, STATX_BTIME, &info) == 0 && info.stx_mask & STATX_BTIME ? info.stx_btime.tv_sec : 0;
}
int cf_rename_new(const char *from, const char *to) { return renameat2(AT_FDCWD, from, AT_FDCWD, to, RENAME_NOREPLACE); }
int cf_clone(int target, int source) { return ioctl(target, FICLONE, source); }
ssize_t cf_copy_range(int source, int target, size_t length) { return copy_file_range(source, NULL, target, NULL, length, 0); }

int cf_sync_disk(const char *path) {
    int fd = open(path, O_RDONLY | O_CLOEXEC | O_NONBLOCK);
    if (fd < 0) return -1;
    int result = syncfs(fd);
    close(fd);
    return result;
}

ssize_t cf_attribute(const char *path, const char *name, void *value, size_t size, int follow) {
    return follow ? getxattr(path, name, value, size) : lgetxattr(path, name, value, size);
}
int cf_set_attribute(const char *path, const char *name, const void *value, size_t size) { return setxattr(path, name, value, size, 0); }
int cf_remove_attribute(const char *path, const char *name) { return removexattr(path, name); }

void cf_copy_attributes(const char *from, int target) {
    enum { most = 65536 };
    char *names = malloc(most), *value = malloc(most);
    ssize_t length = names && value ? llistxattr(from, names, most) : 0;
    for (char *name = names; length > 0 && name < names + length; name += strlen(name) + 1) {
        if (strncmp(name, "user.", 5) != 0) continue;
        ssize_t size = lgetxattr(from, name, value, most);
        if (size >= 0) fsetxattr(target, name, value, size, 0);
    }
    free(names);
    free(value);
}

int cf_hash_password(const char *password, char *out, size_t size) {
    char salt[CRYPT_GENSALT_OUTPUT_SIZE];
    // Without a prefix it is the best that the library knows.
    if (!crypt_gensalt_rn(NULL, 0, NULL, 0, salt, sizeof salt)) return -1;
    struct crypt_data *data = calloc(1, sizeof *data);
    if (!data) return -1;
    const char *hash = crypt_r(password, salt, data);
    int ok = hash && hash[0] == '$' && strlen(hash) < size;
    if (ok) strcpy(out, hash);
    explicit_bzero(data, sizeof *data);
    free(data);
    return ok ? 0 : -1;
}

int cf_memory_file(void) { return memfd_create("larkspur", MFD_CLOEXEC); }
