#pragma once

// The first launch establishes a single private Linux filesystem for the app.
// All later launches must use the same root. cwd and argv[0] are absolute guest
// paths. envp is NUL-separated with a trailing empty entry. FDs are duplicated.
// Returns a positive guest PID on success or negative errno on failure.
// Only successful launches call done, once, asynchronously on a background
// thread. A short-lived process can finish before ck_ish_launch returns.
int ck_ish_launch(const char *root, const char *cwd, int argc, char **argv, const char *envp,
                  int inputFD, int outputFD, int errorFD,
                  void (*done)(int pid, int status, void *context), void *context);

// Stops only the named guest process group. Returns negative errno if absent.
int ck_ish_stop(int pid);

// Legacy demo entry using cwd "/", returning zero for a successful launch.
int ck_ish_run(const char *root, int argc, char **argv, const char *envp,
               int inputFD, int outputFD, int errorFD, void (*done)(int));
