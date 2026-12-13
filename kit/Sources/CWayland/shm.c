#define _GNU_SOURCE
#include "cwayland.h"
#include <fcntl.h>
#include <sys/mman.h>
#include <sys/syscall.h>
#include <unistd.h>

int cwl_shared_memory(size_t size) {
    int fd = memfd_create("larkspur-buffer", MFD_CLOEXEC | MFD_ALLOW_SEALING);
    if (fd < 0) return -1;
    // The server may then map the buffer without fear of it shrinking.
    if (ftruncate(fd, (off_t)size) < 0 || fcntl(fd, F_ADD_SEALS, F_SEAL_SHRINK) < 0) {
        close(fd);
        return -1;
    }
    return fd;
}

int cwl_pipe(int fds[2]) { return pipe2(fds, O_CLOEXEC); }

// Closes by itself in programs that are started later.
int cwl_process_watch(int pid) { return (int)syscall(SYS_pidfd_open, pid, 0); }
