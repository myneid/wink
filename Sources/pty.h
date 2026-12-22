#ifndef WINK_PTY_H
#define WINK_PTY_H

#include <sys/types.h>
#include <libproc.h> // proc_pidpath, for finding the tmux binary a tab runs

// Forks a child attached to a new pseudo-terminal and execs `path`.
// Returns the child pid (or -1) and stores the master side in *master_fd.
pid_t wink_pty_spawn(const char *path, char *const argv[], char *const envp[],
                     const char *cwd, unsigned short cols, unsigned short rows,
                     unsigned short xpixel, unsigned short ypixel, int *master_fd, int graphics_fd);

int wink_pty_resize(int master_fd, unsigned short cols, unsigned short rows,
                    unsigned short xpixel, unsigned short ypixel);

// Window size of a terminal, in cells and pixels (the pixels may be 0).
int wink_get_winsize(int fd, unsigned short *cols, unsigned short *rows,
                     unsigned short *xpixel, unsigned short *ypixel);

// shm_open is variadic, which Swift can't call directly.
int wink_shm_open_readonly(const char *name);

#endif
