/*
 * Probe gralloc.mt6580.so + libGLES_mali.so on NW-A30 Android 6.0.
 */
#include <stdint.h>

extern void *dlopen(const char *filename, int flag);
extern void *dlsym(void *handle, const char *symbol);
extern const char *dlerror(void);
extern int printf(const char *fmt, ...);
extern int fflush(void *stream);
extern void _exit(int status);

#define RTLD_NOW 2

static int g_trace = 0;

int hw_get_module(const char *id, const struct hw_module_t **module) {
    static int (*real_hw_get_module)(const char *, const struct hw_module_t **) = 0;
    if (!real_hw_get_module) {
        void *hw = dlopen("/system/lib/libhardware.so", RTLD_NOW);
        if (hw) real_hw_get_module = dlsym(hw, "hw_get_module");
    }
    int ret = real_hw_get_module ? real_hw_get_module(id, module) : -1;
    printf("  [TRACE] hw_get_module(\"%s\") = %d (mod=%p)\n",
           id ? id : "(null)", ret, (module && *module) ? *module : 0);
    fflush(0);
    return ret;
}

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
        __builtin_va_list ap;
        __builtin_va_start(ap, flags);
        mode = __builtin_va_arg(ap, int);
        __builtin_va_end(ap);
    }
    int ret = raw_syscall3(5 /* __NR_open */, (int)pathname, flags, mode);
    if (g_trace) {
        printf("  [TRACE] open(\"%s\", 0x%x) = %d\n",
               pathname ? pathname : "(null)", flags, ret);
        fflush(0);
    }
    return ret;
}

int ioctl(int fd, unsigned long request, ...) {
    __builtin_va_list ap;
    __builtin_va_start(ap, request);
    int arg = __builtin_va_arg(ap, int);
    __builtin_va_end(ap);
    int ret = raw_syscall3(54 /* __NR_ioctl */, fd, (int)request, arg);
    if (g_trace) {
        printf("  [TRACE] ioctl(fd=%d, req=0x%lx) = %d\n",
               fd, request, ret);
        fflush(0);
    }
    return ret;
}

struct ucontext_arm {
    unsigned long uc_flags;
    void *uc_link;
    struct { void *ss_sp; int ss_flags; unsigned long ss_size; } uc_stack;
    struct {
        unsigned long trap_no, error_code, oldmask;
        unsigned long r0, r1, r2, r3, r4, r5, r6, r7, r8, r9, r10, fp, ip, sp, lr, pc, cpsr, fault_address;
    } mcontext;
};

struct sigaction_arm {
    void (*sa_sigaction)(int, void *, void *);
    unsigned long sa_mask;
    int sa_flags;
    void (*sa_restorer)(void);
};

extern int sigaction(int signum, const struct sigaction_arm *act, struct sigaction_arm *oldact);

static unsigned long g_mali_bias = 0;

static void segv_handler(int sig, void *info, void *uctx) {
    (void)sig; (void)info;
    struct ucontext_arm *uc = (struct ucontext_arm *)uctx;
    printf("!!! SIGSEGV: pc=0x%08lx (mali+0x%lx) lr=0x%08lx (mali+0x%lx)\n",
           uc->mcontext.pc, uc->mcontext.pc - g_mali_bias,
           uc->mcontext.lr, uc->mcontext.lr - g_mali_bias);
    printf("    sp=0x%08lx fault=0x%08lx cpsr=0x%08lx\n",
           uc->mcontext.sp, uc->mcontext.fault_address, uc->mcontext.cpsr);
    printf("    r0=0x%08lx r1=0x%08lx r2=0x%08lx r3=0x%08lx r4=0x%08lx r5=0x%08lx\n",
           uc->mcontext.r0, uc->mcontext.r1, uc->mcontext.r2, uc->mcontext.r3,
           uc->mcontext.r4, uc->mcontext.r5);
    unsigned long *sp = (unsigned long *)uc->mcontext.sp;
    printf("    stack trace (mali range 0x%08lx..0x%08lx):\n", g_mali_bias, g_mali_bias + 0x130000UL);
    for (int i = 0; i < 64; i++) {
        unsigned long v = sp[i];
        if (v >= g_mali_bias && v < g_mali_bias + 0x130000UL) {
            printf("      [sp+0x%02x] 0x%08lx (mali+0x%lx)\n", i * 4, v, v - g_mali_bias);
        }
    }
    fflush(0);
    _exit(139);
}

typedef void *EGLDisplay;
typedef unsigned int EGLBoolean;
typedef int EGLint;

struct hw_module_t;
struct hw_device_t;
struct hw_module_methods_t {
    int (*open)(const struct hw_module_t *, const char *, struct hw_device_t **);
};
struct hw_module_t {
    uint32_t tag;
    uint16_t module_api_version;
    uint16_t hal_api_version;
    const char *id;
    const char *name;
    const char *author;
    struct hw_module_methods_t *methods;
};

int main(void) {
    struct sigaction_arm sa;
    sa.sa_sigaction = segv_handler;
    sa.sa_flags = 4; /* SA_SIGINFO */
    sa.sa_restorer = 0;
    sa.sa_mask = 0;
    sigaction(11, &sa, 0);

    printf("[1] dlopen /system/lib/hw/gralloc.mt6580.so ...\n"); fflush(0);
    void *gr = dlopen("/system/lib/hw/gralloc.mt6580.so", RTLD_NOW);
    if (!gr) {
        printf("  FAIL gralloc: %s\n", dlerror()); fflush(0);
    } else {
        struct hw_module_t *hmi = dlsym(gr, "HMI");
        printf("  OK gralloc=%p HMI=%p id=%s name=%s\n",
               gr, hmi, hmi ? hmi->id : "?", hmi ? hmi->name : "?"); fflush(0);
        if (hmi && hmi->methods && hmi->methods->open) {
            struct hw_device_t *dev = 0;
            int r = hmi->methods->open(hmi, "gpu0", &dev);
            printf("  gralloc open(gpu0) = %d dev=%p\n", r, dev); fflush(0);
            struct hw_device_t *fb = 0;
            int r2 = hmi->methods->open(hmi, "fb0", &fb);
            printf("  gralloc open(fb0)  = %d fb=%p\n", r2, fb); fflush(0);
        }
    }

    printf("[2] dlopen /system/lib/egl/libGLES_mali.so ...\n"); fflush(0);
    g_trace = 1;
    void *mali = dlopen("/system/lib/egl/libGLES_mali.so", RTLD_NOW);
    g_trace = 0;
    if (!mali) {
        printf("  FAIL mali: %s\n", dlerror()); fflush(0);
        return 1;
    }
    EGLDisplay (*p_eglGetDisplay)(void *) = dlsym(mali, "eglGetDisplay");
    EGLBoolean (*p_eglInitialize)(EGLDisplay, EGLint *, EGLint *) = dlsym(mali, "eglInitialize");
    const char *(*p_eglQueryString)(EGLDisplay, EGLint) = dlsym(mali, "eglQueryString");
    EGLint (*p_eglGetError)(void) = dlsym(mali, "eglGetError");
    g_mali_bias = (unsigned long)p_eglGetDisplay - 0x685d8UL;
    printf("  OK mali=%p bias=0x%lx getDisplay=%p init=%p\n", mali, g_mali_bias, p_eglGetDisplay, p_eglInitialize); fflush(0);

    if (p_eglGetDisplay && p_eglInitialize) {
        unsigned long *p180 = (unsigned long *)(g_mali_bias + 0x13a180UL);
        unsigned long *p184 = (unsigned long *)(g_mali_bias + 0x13a184UL);
        printf("  before: [13a180]=0x%08lx [13a184]=0x%08lx\n", *p180, *p184); fflush(0);
        printf("  calling eglGetDisplay(0)...\n"); fflush(0);
        g_trace = 1;
        EGLDisplay dpy = p_eglGetDisplay((void *)0);
        g_trace = 0;
        printf("  after:  [13a180]=0x%08lx (mali+0x%lx) [13a184]=0x%08lx (mali+0x%lx)\n",
               *p180, *p180 - g_mali_bias, *p184, *p184 - g_mali_bias); fflush(0);
        printf("  eglGetDisplay(0) = %p (err=0x%x)\n", dpy, p_eglGetError ? p_eglGetError() : 0); fflush(0);
        if (dpy) {
            EGLint maj = 0, min = 0;
            EGLBoolean ok = p_eglInitialize(dpy, &maj, &min);
            printf("  eglInitialize = %u (v%d.%d, err=0x%x)\n",
                   ok, maj, min, p_eglGetError ? p_eglGetError() : 0); fflush(0);
            if (ok && p_eglQueryString) {
                printf("  EGL_VENDOR     = %s\n", p_eglQueryString(dpy, 0x3053));
                printf("  EGL_VERSION    = %s\n", p_eglQueryString(dpy, 0x3054));
                printf("  EGL_EXTENSIONS = %s\n", p_eglQueryString(dpy, 0x3055));
                fflush(0);
            }
        }
    }

    printf("[3] dlopen /system/lib/libEGL.so ...\n"); fflush(0);
    void *egl = dlopen("/system/lib/libEGL.so", RTLD_NOW);
    if (!egl) {
        printf("  FAIL libEGL: %s\n", dlerror()); fflush(0);
    } else {
        EGLDisplay (*e_getDisplay)(void *) = dlsym(egl, "eglGetDisplay");
        EGLBoolean (*e_init)(EGLDisplay, EGLint *, EGLint *) = dlsym(egl, "eglInitialize");
        EGLint (*e_getError)(void) = dlsym(egl, "eglGetError");
        printf("  OK libEGL=%p getDisplay=%p init=%p\n", egl, e_getDisplay, e_init); fflush(0);
        if (e_getDisplay && e_init) {
            EGLDisplay dpy = e_getDisplay((void *)0);
            printf("  libEGL eglGetDisplay(0) = %p (err=0x%x)\n", dpy, e_getError ? e_getError() : 0); fflush(0);
            if (dpy) {
                EGLint maj = 0, min = 0;
                EGLBoolean ok = e_init(dpy, &maj, &min);
                printf("  libEGL eglInitialize = %u (v%d.%d, err=0x%x)\n",
                       ok, maj, min, e_getError ? e_getError() : 0); fflush(0);
            }
        }
    }
    return 0;
}

void _start(void) {
    _exit(main());
}
