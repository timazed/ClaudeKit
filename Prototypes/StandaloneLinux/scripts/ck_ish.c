// This translation unit extends the pinned iSH ARM64 kernel/init.c, whose
// open_fd_from_actual_fd helper preserves pipe metadata for the guest.
#include "kernel/init.c"
#include "ck_ish.h"
#include <stdatomic.h>
#include <resolv.h>
#include <netdb.h>
#include <fcntl.h>
#include <stdio.h>

// Use only the host's configured name servers. No public resolver fallback.
static void ck_dns(int root) {
    struct __res_state resolver = {0};
    if (res_ninit(&resolver) != 0) return;
    union res_sockaddr_union servers[MAXNS];
    int count = res_getservers(&resolver, servers, MAXNS);
    int etc = openat(root, "etc", O_RDONLY | O_DIRECTORY | O_NOFOLLOW);
    if (etc >= 0) {
        int file = openat(etc, "resolv.conf", O_WRONLY | O_CREAT | O_TRUNC | O_NOFOLLOW, 0644);
        if (file >= 0) {
            for (int i = 0; i < count && i < MAXNS; i++) {
                char host[NI_MAXHOST];
                struct sockaddr *addr = (struct sockaddr *)&servers[i];
                if (addr->sa_len && getnameinfo(addr, addr->sa_len, host, sizeof(host), NULL, 0, NI_NUMERICHOST) == 0)
                    dprintf(file, "nameserver %s\n", host);
            }
            close(file);
        }
        close(etc);
    }
    res_ndestroy(&resolver);
}

static int ck_prepare(const char *root) {
    int dir = open(root, O_RDONLY | O_DIRECTORY);
    if (dir < 0) return -errno;
    ck_dns(dir);
    int dev = openat(dir, "dev", O_RDONLY | O_DIRECTORY | O_NOFOLLOW);
    int err = dev < 0 ? -errno : 0;
    close(dir);
    if (err) return err;
    const char *names[] = {"null", "zero", "full", "random", "urandom", NULL};
    for (int i = 0; names[i]; i++) {
        int fd = openat(dev, names[i], O_CREAT | O_NOFOLLOW | O_RDWR, 0600);
        if (fd < 0) { err = -errno; break; }
        close(fd);
    }
    close(dev);
    return err;
}

static atomic_flag ck_started = ATOMIC_FLAG_INIT;
static void (*ck_completed)(int);
static int ck_pid;

static void ck_exit(struct task *task, int status) {
    if (task->tgid == ck_pid && ck_completed != NULL)
        ck_completed((status & 0xff) ? 128 + (status & 0xff) : status >> 8);
}

int ck_ish_run(const char *root, int argc, char **argv, const char *envp,
               int inputFD, int outputFD, int errorFD, void (*done)(int)) {
    if (!root || !argv || argc < 1 || !argv[0] || argv[0][0] != '/' || !envp)
        return -EINVAL;
    if (atomic_flag_test_and_set(&ck_started))
        return -EBUSY;
    char args[65536];
    size_t used = 0;
    for (int i = 0; i < argc; i++) {
        if (!argv[i]) return -EINVAL;
        size_t len = strlen(argv[i]) + 1;
        if (len >= sizeof(args) - used) return -E2BIG;
        memcpy(args + used, argv[i], len);
        used += len;
    }
    args[used] = 0;

    int err = ck_prepare(root);
    if (err < 0) return err;
    err = mount_root(&realfs, root);
    if (err < 0) return err;
    // Never let the CLI run as init. PID 1 exiting would terminate the app.
    err = become_first_process();
    if (err < 0) return err;
    err = do_mount(&procfs, "proc", "/proc", "", 0);
    if (err < 0) return err;
    err = become_new_init_child();
    if (err < 0) return err;
    int source[] = {inputFD, outputFD, errorFD};
    for (int i = 0; i < 3; i++) {
        int fd = dup(source[i]);
        if (fd < 0) return -errno;
        current->files->files[i] = open_fd_from_actual_fd(fd);
        if (!current->files->files[i]) { close(fd); return -ENOMEM; }
        // Bun waits indefinitely for epoll on iSH's inherited output pipes.
        // Present synchronous output sinks so it writes directly. Keep the
        // actual pipes in memory, and preserve stdin's streaming semantics.
        if (i > 0 && S_ISFIFO(current->files->files[i]->stat.mode)) {
            current->files->files[i]->type = S_IFREG;
            current->files->files[i]->stat.mode = S_IFREG | 0600;
        }
    }
    err = do_execve(argv[0], argc, args, envp);
    if (err < 0) return err;
    ck_pid = current->pid;
    ck_completed = done;
    exit_hook = ck_exit;
    struct task *child = current;
    current = NULL;
    return task_start(child);
}
