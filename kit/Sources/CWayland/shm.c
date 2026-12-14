#define _GNU_SOURCE
#include <sys/timerfd.h>
#include <time.h>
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

int cwl_wake_open(void) { return timerfd_create(CLOCK_REALTIME, TFD_CLOEXEC | TFD_NONBLOCK); }
void cwl_wake_set(int fd, double seconds) {
    struct itimerspec when = {0};
    if (seconds > 0) {
        when.it_value.tv_sec = (time_t)seconds;
        when.it_value.tv_nsec = (long)((seconds - (double)(time_t)seconds) * 1e9);
        if (when.it_value.tv_sec == 0 && when.it_value.tv_nsec == 0) when.it_value.tv_nsec = 1;
    }
    timerfd_settime(fd, TFD_TIMER_ABSTIME | TFD_TIMER_CANCEL_ON_SET, &when, NULL);
}

// Closes by itself in programs that are started later.
int cwl_process_watch(int pid) { return (int)syscall(SYS_pidfd_open, pid, 0); }
