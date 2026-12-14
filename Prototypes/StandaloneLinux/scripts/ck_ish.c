#include <dispatch/dispatch.h>
#include <mach/mach.h>
#include <os/proc.h>
#include <TargetConditionals.h>
// This translation unit extends the pinned iSH ARM64 kernel/init.c, whose
// open_fd_from_actual_fd helper preserves pipe metadata for the guest.
#include "kernel/init.c"
#include "ck_ish.h"
#include <limits.h>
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

// Serialize host-side bookkeeping, never guest execution. iSH uses a thread-local
// current task. Never return to the Swift thread pool with that variable set.
static pthread_mutex_t gate = PTHREAD_MUTEX_INITIALIZER;
static struct task *init_task;
static char mounted_root[PATH_MAX];
static int mount_error;
struct process {
    int pid;
    void (*done)(int, int, void *);
    void (*legacy)(int);
    void *context;
    struct process *next;
};
static struct process *active;

// iSH's default page ledger counts a 256 MiB Bun virtual reservation as
// 1 GiB on 16 KiB hosts. Feed the kernel the app's actual dirty footprint
// and remaining allowance, as in the upstream iPhone host.
static dispatch_source_t memory_timer;
static void sample_memory(void *unused) {
    (void)unused;
    task_vm_info_data_t info;
    mach_msg_type_number_t count = TASK_VM_INFO_COUNT;
    if (task_info(mach_task_self(), TASK_VM_INFO, (task_info_t)&info, &count) != KERN_SUCCESS)
        return;
    uint64_t used = info.phys_footprint;
#if TARGET_OS_SIMULATOR || TARGET_OS_OSX
    // Desktop processes have no per-app iOS memory allowance. Retain the
    // original 2 GiB budget measured against actual footprint instead.
    uint64_t budget = 2ULL << 30;
    uint64_t available = used < budget ? budget - used : 0;
#else
    uint64_t available = os_proc_available_memory();
#endif
    ish_set_memory_status(used + available, available, available == 0);
}

static void start_sampling(void) {
    sample_memory(NULL);
    if (memory_timer) return;
    memory_timer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0,
                                           dispatch_get_global_queue(QOS_CLASS_UTILITY, 0));
    dispatch_source_set_timer(memory_timer, dispatch_time(DISPATCH_TIME_NOW, 250 * NSEC_PER_MSEC),
                              250 * NSEC_PER_MSEC, 50 * NSEC_PER_MSEC);
    dispatch_source_set_event_handler_f(memory_timer, sample_memory);
    dispatch_resume(memory_timer);
}

static void stop_sampling_if_idle(void) {
    if (active || !memory_timer) return;
    dispatch_source_cancel(memory_timer);
    dispatch_release(memory_timer);
    memory_timer = NULL;
}

static struct process **lookup(int pid) {
    struct process **slot = &active;
    while (*slot && (*slot)->pid != pid) slot = &(*slot)->next;
    return slot;
}

static void reap(void *data) {
    uintptr_t value = (uintptr_t)data;
    int pid = value >> 16;
    int status = value & 0xffff;
    pthread_mutex_lock(&gate);
    struct process **slot = lookup(pid);
    struct process *entry = *slot;
    if (entry) *slot = entry->next;
    stop_sampling_if_idle();
    current = init_task;
    sys_wait4(pid, 0, 1 /* WNOHANG */, 0);
    current = NULL;
    pthread_mutex_unlock(&gate);
    if (entry) {
        int code = (status & 0xff) ? 128 + (status & 0xff) : status >> 8;
        if (entry->done) entry->done(pid, code, entry->context);
        if (entry->legacy) entry->legacy(code);
        free(entry);
    }
}

static void ck_exit(struct task *task, int status) {
    // Called with iSH's pids_lock held. Wait and notify Swift only after release.
    struct task *leader = task->group->leader;
    if (leader->parent != init_task) return;
    if (task->group->doing_group_exit) status = task->group->group_exit_code;
    uintptr_t value = ((uintptr_t)leader->pid << 16) | (status & 0xffff);
    dispatch_async_f(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), (void *)value, reap);
}

static int setup(const char *root) {
    char canonical[PATH_MAX];
    if (!realpath(root, canonical)) return -errno;
    if (mount_error) return mount_error;
    if (init_task) return strcmp(canonical, mounted_root) ? -EXDEV : 0;
    int err = ck_prepare(canonical);
    if (err < 0) return err;
    err = mount_root(&realfs, canonical);
    if (err < 0) return err;
    // Keep PID 1 reserved. Guest PID 1 exiting would terminate the host process.
    err = become_first_process();
    if (err < 0) return mount_error = err;
    err = do_mount(&procfs, "proc", "/proc", "", 0);
    if (err < 0) return mount_error = err;
    strcpy(mounted_root, canonical);
    init_task = current;
    exit_hook = ck_exit;
    return 0;
}

static int start_child(const char *cwd, int argc, const char *args, const char *envp,
                       const int source[3]) {
    struct fd *pwd = generic_open(cwd, O_RDONLY_ | O_DIRECTORY_, 0);
    if (IS_ERR(pwd)) return PTR_ERR(pwd);
    fs_chdir(current->fs, pwd);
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
    int err = do_execve(args, argc, args, envp);
    if (err < 0) return err;
    return task_start(current);
}

static void discard_unstarted(void) {
    // do_exit would call pthread_exit on the Swift worker. Release the failed
    // guest's resources and use init's normal wait path for its PID and group.
    int pid = current->pid;
    fdtable_release(current->files);
    fs_info_release(current->fs);
    mm_release(current->mm);
    lock(&pids_lock);
    sighand_release(current->sighand);
    current->zombie = true;
    unlock(&pids_lock);
    current = init_task;
    sys_wait4(pid, 0, 1, 0);
}

static int launch(const char *root, const char *cwd, int argc, char **argv, const char *envp,
                  int inputFD, int outputFD, int errorFD, struct process callbacks) {
    if (!root || !cwd || cwd[0] != '/' || !argv || argc < 1 || !argv[0] || argv[0][0] != '/' || !envp)
        return -EINVAL;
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
    struct process *entry = malloc(sizeof(*entry));
    if (!entry) return -ENOMEM;
    *entry = callbacks;
    pthread_mutex_lock(&gate);
    int result = setup(root);
    if (!result) {
        start_sampling();
        result = become_new_init_child();
    }
    if (!result) {
        entry->pid = current->pid;
        int source[] = {inputFD, outputFD, errorFD};
        result = start_child(cwd, argc, args, envp, source);
        if (!result) {
            entry->next = active;
            active = entry;
            result = entry->pid;
        } else {
            discard_unstarted();
        }
    }
    current = NULL;
    stop_sampling_if_idle();
    pthread_mutex_unlock(&gate);
    if (result < 0) free(entry);
    return result;
}

int ck_ish_launch(const char *root, const char *cwd, int argc, char **argv, const char *envp,
                  int inputFD, int outputFD, int errorFD,
                  void (*done)(int, int, void *), void *context) {
    return launch(root, cwd, argc, argv, envp, inputFD, outputFD, errorFD,
                  (struct process){ .done = done, .context = context });
}

int ck_ish_stop(int pid) {
    if (pid <= 1) return -EINVAL;
    pthread_mutex_lock(&gate);
    int err = -ESRCH;
    if (*lookup(pid)) {
        current = init_task;
        err = sys_kill(-pid, SIGKILL_);
        current = NULL;
    }
    pthread_mutex_unlock(&gate);
    return err;
}

int ck_ish_run(const char *root, int argc, char **argv, const char *envp,
               int inputFD, int outputFD, int errorFD, void (*done)(int)) {
    int pid = launch(root, "/", argc, argv, envp, inputFD, outputFD, errorFD,
                     (struct process){ .legacy = done });
    return pid > 0 ? 0 : pid;
}
