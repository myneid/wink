#include "pty.h"

#include <fcntl.h>
#include <signal.h>
#include <sys/mman.h>
#include <sys/ioctl.h>
#include <unistd.h>
#include <util.h>

pid_t wink_pty_spawn(const char *path, char *const argv[], char *const envp[],
                     const char *cwd, unsigned short cols, unsigned short rows,
                     unsigned short xpixel, unsigned short ypixel, int *master_fd, int graphics_fd) {
  struct winsize ws = {.ws_row = rows, .ws_col = cols, .ws_xpixel = xpixel, .ws_ypixel = ypixel};
  pid_t pid = forkpty(master_fd, NULL, NULL, &ws);
  if (pid == 0) {
    // Child: only async-signal-safe calls from here on.
    for (int sig = 1; sig < NSIG; sig++) signal(sig, SIG_DFL);
    sigset_t none;
    sigemptyset(&none);
    sigprocmask(SIG_SETMASK, &none, NULL);
    // Only this tab inherits its graphics writer. All other tabs' pipes
    // stay close-on-exec. Keep the original number to avoid shell stdio.
    if (graphics_fd >= 3) fcntl(graphics_fd, F_SETFD, 0);
    if (cwd) chdir(cwd);
    execve(path, argv, envp);
    _exit(127);
  }
  if (pid > 0) {
    fcntl(*master_fd, F_SETFD, FD_CLOEXEC);
  }
  return pid;
}

int wink_pty_resize(int master_fd, unsigned short cols, unsigned short rows,
                    unsigned short xpixel, unsigned short ypixel) {
  struct winsize ws = {.ws_row = rows, .ws_col = cols, .ws_xpixel = xpixel, .ws_ypixel = ypixel};
  return ioctl(master_fd, TIOCSWINSZ, &ws);
}

int wink_shm_open_readonly(const char *name) {
  return shm_open(name, O_RDONLY);
}

int wink_get_winsize(int fd, unsigned short *cols, unsigned short *rows,
                     unsigned short *xpixel, unsigned short *ypixel) {
  struct winsize ws = {0};
  if (ioctl(fd, TIOCGWINSZ, &ws) != 0) return -1;
  *cols = ws.ws_col; *rows = ws.ws_row; *xpixel = ws.ws_xpixel; *ypixel = ws.ws_ypixel;
  return 0;
}
