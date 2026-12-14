// Single launch per app. root is a private writable folder containing a Linux filesystem.
// argv[0] must be an absolute executable path in the guest. envp is NUL-separated,
// with a trailing empty entry. FDs are duplicated. The caller retains its descriptors.
// Returns zero after starting the guest, or a negative error. Completion runs on
// an emulator thread and must not block or reenter the guest.
int ck_ish_run(const char *root, int argc, char **argv, const char *envp,
               int inputFD, int outputFD, int errorFD, void (*done)(int));
