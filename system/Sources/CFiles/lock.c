#define _GNU_SOURCE
#include "lock.h"

#include <errno.h>
#include <fcntl.h>
#include <linux/audit.h>
#include <linux/filter.h>
#include <linux/landlock.h>
#include <linux/seccomp.h>
#include <stddef.h>
#include <spawn.h>
#include <sys/prctl.h>
#include <sys/stat.h>
#include <sys/syscall.h>
#include <sys/wait.h>
#include <unistd.h>

#define READ (LANDLOCK_ACCESS_FS_READ_FILE | LANDLOCK_ACCESS_FS_READ_DIR)
#define RUN (READ | LANDLOCK_ACCESS_FS_EXECUTE)

static void allow(int rules, const char *path, __u64 what) {
	int fd = open(path, O_PATH | O_CLOEXEC);
	if (fd < 0) return;
	struct stat info;
	// A file has no entries that could be listed or made.
	if (fstat(fd, &info) == 0 && !S_ISDIR(info.st_mode)) what &= LANDLOCK_ACCESS_FS_READ_FILE | LANDLOCK_ACCESS_FS_WRITE_FILE | LANDLOCK_ACCESS_FS_EXECUTE | LANDLOCK_ACCESS_FS_TRUNCATE;
	struct landlock_path_beneath_attr rule = {.allowed_access = what, .parent_fd = fd};
	syscall(SYS_landlock_add_rule, rules, LANDLOCK_RULE_PATH_BENEATH, &rule, 0);
	close(fd);
}

static int lock_files(const char *file, const char *folder) {
	long version = syscall(SYS_landlock_create_ruleset, NULL, 0, LANDLOCK_CREATE_RULESET_VERSION);
	if (version < 1) return -1;
	struct landlock_ruleset_attr all = {.handled_access_fs = (LANDLOCK_ACCESS_FS_MAKE_SYM << 1) - 1};
	if (version >= 2) all.handled_access_fs |= LANDLOCK_ACCESS_FS_REFER;
	if (version >= 3) all.handled_access_fs |= LANDLOCK_ACCESS_FS_TRUNCATE;
	__u64 change = all.handled_access_fs & ~(__u64)LANDLOCK_ACCESS_FS_EXECUTE;
	// Nobody outside can be reached or signalled either.
#ifdef LANDLOCK_SCOPE_SIGNAL
	if (version >= 6) all.scoped = LANDLOCK_SCOPE_ABSTRACT_UNIX_SOCKET | LANDLOCK_SCOPE_SIGNAL;
#endif
	int rules = syscall(SYS_landlock_create_ruleset, &all, sizeof all, 0);
	if (rules < 0) return -1;
	const char *system[] = {"/usr", "/lib", "/lib64", "/bin", "/opt/larkspur"};
	for (unsigned i = 0; i < sizeof system / sizeof *system; i++) allow(rules, system[i], RUN);
	const char *known[] = {"/etc/fonts", "/etc/ld.so.cache", "/etc/alternatives", "/var/cache/fontconfig", "/sys/devices/system/cpu", "/dev/urandom"};
	for (unsigned i = 0; i < sizeof known / sizeof *known; i++) allow(rules, known[i], READ);
	allow(rules, "/dev/null", READ | LANDLOCK_ACCESS_FS_WRITE_FILE);
	if (file) allow(rules, file, READ);
	if (folder) allow(rules, folder, change);
	int done = syscall(SYS_landlock_restrict_self, rules, 0);
	close(rules);
	return done;
}

#if defined __x86_64__
#define MACHINE AUDIT_ARCH_X86_64
#elif defined __aarch64__
#define MACHINE AUDIT_ARCH_AARCH64
#else
#error "The system calls of this processor are not known here."
#endif
#define NO(call) BPF_JUMP(BPF_JMP | BPF_JEQ | BPF_K, SYS_##call, 0, 1), BPF_STMT(BPF_RET | BPF_K, SECCOMP_RET_ERRNO | EPERM)

static int lock_calls(void) {
	struct sock_filter filter[] = {
		BPF_STMT(BPF_LD | BPF_W | BPF_ABS, offsetof(struct seccomp_data, arch)),
		BPF_JUMP(BPF_JMP | BPF_JEQ | BPF_K, MACHINE, 1, 0),
		BPF_STMT(BPF_RET | BPF_K, SECCOMP_RET_KILL_PROCESS),
		BPF_STMT(BPF_LD | BPF_W | BPF_ABS, offsetof(struct seccomp_data, nr)),
#ifdef __x86_64__
		// The same calls under other numbers.
		BPF_JUMP(BPF_JMP | BPF_JGE | BPF_K, 0x40000000, 0, 1), BPF_STMT(BPF_RET | BPF_K, SECCOMP_RET_ERRNO | ENOSYS),
#endif
		// No way to others: no connections (a pair only reaches itself), no looking into them, no new surroundings.
		NO(socket), NO(connect), NO(ptrace), NO(process_vm_readv), NO(process_vm_writev), NO(pidfd_getfd),
		NO(io_uring_setup), NO(bpf), NO(perf_event_open), NO(userfaultfd), NO(keyctl), NO(add_key), NO(request_key),
		NO(unshare), NO(setns), NO(mount), NO(umount2), NO(open_tree), NO(move_mount), NO(fsopen), NO(pivot_root), NO(chroot),
		BPF_STMT(BPF_RET | BPF_K, SECCOMP_RET_ALLOW),
	};
	struct sock_fprog program = {.len = sizeof filter / sizeof *filter, .filter = filter};
	return prctl(PR_SET_SECCOMP, SECCOMP_MODE_FILTER, &program);
}

int larkspur_lock_down(const char *file, const char *folder) {
	if (prctl(PR_SET_NO_NEW_PRIVS, 1, 0, 0, 0) != 0) return -1;
	int files = lock_files(file, folder), calls = lock_calls();
	return files == 0 && calls == 0 ? 0 : -1;
}

extern char **environ;

int larkspur_run(const char *program, char *const words[]) {
	posix_spawn_file_actions_t quiet;
	posix_spawn_file_actions_init(&quiet);
	for (int fd = 0; fd < 3; fd++) posix_spawn_file_actions_addopen(&quiet, fd, "/dev/null", O_RDWR, 0);
	pid_t pid;
	int failed = posix_spawn(&pid, program, &quiet, NULL, words, environ), status = -1;
	posix_spawn_file_actions_destroy(&quiet);
	if (failed) return -1;
	while (waitpid(pid, &status, 0) < 0 && errno == EINTR) {}
	return WIFEXITED(status) ? WEXITSTATUS(status) : -1;
}
