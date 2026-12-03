/* Boot the unmodified Linux kselftest as an ordinary userspace process. */
#define _GNU_SOURCE
#include <errno.h>
#include <stdio.h>
#include <stdlib.h>
#include <sys/mount.h>
#include <sys/wait.h>
#include <unistd.h>

static void fail(const char *reason)
{
    fprintf(stderr, "SUPM-SELFTEST-FAIL %s\n", reason);
    fflush(stderr);
    for (;;)
        pause();
}

int main(void)
{
    int status;
    pid_t child, waited;

    if (mount("proc", "/proc", "proc", 0, NULL) != 0)
        fail("mount proc");
    child = fork();
    if (child < 0)
        fail("fork");
    if (child == 0) {
        execl("/pointer_masking", "pointer_masking", (char *)NULL);
        _exit(127);
    }
    do {
        waited = waitpid(child, &status, 0);
    } while (waited < 0 && errno == EINTR);
    if (waited != child || !WIFEXITED(status) || WEXITSTATUS(status) != 0)
        fail("upstream selftest failed");
    puts("SUPM-SELFTEST-PASS");
    fflush(stdout);
    for (;;)
        pause();
}
