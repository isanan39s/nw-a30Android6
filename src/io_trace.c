#include <stdarg.h>

extern int printf(const char *fmt, ...);
extern int fflush(void *stream);

static inline int raw_syscall3(int nr, int a0, int a1, int a2) {
    register int r7 __asm__("r7") = nr;
    register int r0 __asm__("r0") = a0;
    register int r1 __asm__("r1") = a1;
    register int r2 __asm__("r2") = a2;
    __asm__ volatile("svc #0" : "+r"(r0) : "r"(r7), "r"(r1), "r"(r2) : "memory");
    return r0;
}

int open(const char *pathname, int flags, ...) {
    int mode = 0;
    if (flags & 0100) {
        va_list ap;
        va_start(ap, flags);
        mode = va_arg(ap, int);
        va_end(ap);
    }
    int ret = raw_syscall3(5, (int)pathname, flags, mode);
    if (pathname && pathname[0] == '/' && pathname[1] == 'd') {
        printf("  [IO] open(\"%s\", 0x%x) = %d\n", pathname, flags, ret);
        fflush(0);
    }
    return ret;
}

int openat(int dirfd, const char *pathname, int flags, ...) {
    int mode = 0;
    if (flags & 0100) {
        va_list ap;
        va_start(ap, flags);
        mode = va_arg(ap, int);
        va_end(ap);
    }
    int ret = raw_syscall3(322 /* __NR_openat */, dirfd, (int)pathname, flags);
    if (pathname && pathname[0] == '/' && pathname[1] == 'd') {
        printf("  [IO] openat(%d, \"%s\", 0x%x) = %d\n", dirfd, pathname, flags, ret);
        fflush(0);
    }
    return ret;
}

int __open_2(const char *pathname, int flags) {
    int ret = raw_syscall3(5, (int)pathname, flags, 0);
    if (pathname && pathname[0] == '/' && pathname[1] == 'd') {
        printf("  [IO] __open_2(\"%s\", 0x%x) = %d\n", pathname, flags, ret);
        fflush(0);
    }
    return ret;
}

int ioctl(int fd, unsigned long request, ...) {
    va_list ap;
    va_start(ap, request);
    int arg = va_arg(ap, int);
    va_end(ap);
    int ret = raw_syscall3(54, fd, (int)request, arg);
    if (ret < 0) {
        printf("  [IO] ioctl(fd=%d, req=0x%lx) = %d\n", fd, request, ret);
        fflush(0);
    }
    return ret;
}
