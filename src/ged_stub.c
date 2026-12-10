/*
 * Android 6.0 Mali-450 / MTK6580 compatibility shim (libged.so) for NW-A30.
 *
 * Provides:
 *  - Android 7.0/8.1 symbols needed by r8p0 libGLES_mali.so & libgralloc_extra.so
 *    (atrace_*, __aeabi_*, __read_chk, __write_chk, ged_ge_*)
 *  - Mali-450 (0xcf07xxxx) -> Mali-400 (0xcd070101) PP product ID translation
 *    on ioctl(0x80108402) so MT6580 r8p0 accepts NW-A30's Mali-450 GPU
 *  - hw_get_module("gralloc") hook (when LD_PRELOAD'd) wrapping fb->post to
 *    blit & pan rendered ION buffers to NW-A30's /dev/graphics/fb0
 *  - MediaTek DRVB bypass stubs
 */
#include <stddef.h>
#include <stdint.h>

extern void *dlopen(const char *filename, int flag);
extern void *dlsym(void *handle, const char *symbol);
extern int strcmp(const char *a, const char *b);
extern void *memcpy(void *dst, const void *src, size_t n);
extern void *mmap(void *addr, size_t len, int prot, int flags, int fd, long offset);
extern long syscall(long number, ...);

/* --- atrace stubs --- */
uint64_t atrace_enabled_tags = 0;
int atrace_is_ready = 0;

void atrace_setup(void) {}
uint64_t atrace_get_enabled_tags(void) { return 0; }
void atrace_begin_body(const char *name) { (void)name; }
void atrace_end_body(void) {}
void atrace_async_begin_body(const char *name, int32_t cookie) { (void)name; (void)cookie; }
void atrace_async_end_body(const char *name, int32_t cookie) { (void)name; (void)cookie; }
void atrace_int_body(const char *name, int32_t value) { (void)name; (void)value; }
void atrace_int64_body(const char *name, int64_t value) { (void)name; (void)value; }

/* --- AEABI memory helpers (compiled with -fno-builtin) --- */
void __aeabi_memcpy(void *dest, const void *src, size_t n) {
    uint8_t *d = (uint8_t *)dest;
    const uint8_t *s = (const uint8_t *)src;
    while (n--) *d++ = *s++;
}
void __aeabi_memcpy4(void *dest, const void *src, size_t n) { __aeabi_memcpy(dest, src, n); }
void __aeabi_memcpy8(void *dest, const void *src, size_t n) { __aeabi_memcpy(dest, src, n); }

void __aeabi_memmove(void *dest, const void *src, size_t n) {
    uint8_t *d = (uint8_t *)dest;
    const uint8_t *s = (const uint8_t *)src;
    if (d < s) {
        while (n--) *d++ = *s++;
    } else {
        d += n; s += n;
        while (n--) *--d = *--s;
    }
}
void __aeabi_memmove4(void *dest, const void *src, size_t n) { __aeabi_memmove(dest, src, n); }
void __aeabi_memmove8(void *dest, const void *src, size_t n) { __aeabi_memmove(dest, src, n); }

void __aeabi_memset(void *dest, size_t n, int c) {
    uint8_t *d = (uint8_t *)dest;
    while (n--) *d++ = (uint8_t)c;
}
void __aeabi_memset4(void *dest, size_t n, int c) { __aeabi_memset(dest, n, c); }
void __aeabi_memset8(void *dest, size_t n, int c) { __aeabi_memset(dest, n, c); }

void __aeabi_memclr(void *dest, size_t n) { __aeabi_memset(dest, n, 0); }
void __aeabi_memclr4(void *dest, size_t n) { __aeabi_memset(dest, n, 0); }
void __aeabi_memclr8(void *dest, size_t n) { __aeabi_memset(dest, n, 0); }

/* --- Fortify read/write wrappers --- */
long __write_chk(int fd, const void *buf, size_t count, size_t buf_size) {
    (void)buf_size;
    return syscall(4 /* __NR_write */, fd, buf, count);
}

long __read_chk(int fd, void *buf, size_t count, size_t buf_size) {
    (void)buf_size;
    return syscall(3 /* __NR_read */, fd, buf, count);
}

/* --- MTK GED stubs (NW-A30 kernel has no /dev/ged) ---
 * ged_ge_alloc MUST return a valid >= 0 fd so Binder can dup() native_handle_t. */
int ged_ge_alloc(int region_num, uint32_t *region_sizes) {
    (void)region_num; (void)region_sizes;
    return (int)syscall(5 /* __NR_open */, "/dev/null", 0 /* O_RDONLY */, 0);
}
int ged_ge_get(int ge_fd, int region_id, int u32_offset, int u32_size, uint32_t *output_data) {
    (void)ge_fd; (void)region_id; (void)u32_offset;
    if (output_data && u32_size > 0) __aeabi_memclr(output_data, (size_t)u32_size * 4U);
    return 0;
}
int ged_ge_set(int ge_fd, int region_id, int u32_offset, int u32_size, uint32_t *input_data) {
    (void)ge_fd; (void)region_id; (void)u32_offset; (void)u32_size; (void)input_data;
    return 0;
}
int ged_ge_query(int ge_fd, int info_type, void *info) {
    (void)ge_fd; (void)info_type; (void)info;
    return 0;
}

/* --- Mali-450 -> Mali-400 PP product ID ioctl translation --- */
int ioctl(int fd, unsigned long req, void *arg) {
    long r = syscall(54 /* __NR_ioctl */, fd, req, arg);
    if (r == 0 && req == 0x80108402UL && arg) {
        uint32_t *w = (uint32_t *)arg;
        if ((w[2] >> 16) == 0xcf07U) {
            w[2] = 0xcd070101U;
        }
    }
    return (int)r;
}

/* --- Walkman fb0 post hook via hw_get_module("gralloc") --- */
struct hw_mod_methods_min {
    int (*open)(const void *, const char *, void **);
};
struct gralloc_mod_min {
    uint32_t tag;
    uint16_t mod_api, hal_api;
    const char *id, *name, *author;
    struct hw_mod_methods_min *methods;
    void *dso;
    uint32_t reserved[25];
    int (*registerBuffer)(const void *, const void *);
    int (*unregisterBuffer)(const void *, const void *);
    int (*lock)(const void *, const void *, int, int, int, int, int, void **);
    int (*unlock)(const void *, const void *);
};

static const struct gralloc_mod_min *g_gr_mod = 0;
static int (*g_orig_gr_open)(const void *, const char *, void **) = 0;
static struct hw_mod_methods_min g_wrapped_methods;
static int g_fb_fd = -1;
static unsigned char *g_fb_map = 0;
static uint32_t g_fb_vinfo[40];
static int g_fb_w = 480, g_fb_h = 800, g_fb_buf = 0;

static void init_walkman_fb(void) {
    if (g_fb_fd >= 0) return;
    g_fb_fd = (int)syscall(5 /* __NR_open */, "/dev/graphics/fb0", 2 /* O_RDWR */, 0);
    if (g_fb_fd < 0) return;
    if (syscall(54 /* __NR_ioctl */, g_fb_fd, 0x4600 /* FBIOGET_VSCREENINFO */, g_fb_vinfo) == 0) {
        if (g_fb_vinfo[0] > 0 && g_fb_vinfo[1] > 0) {
            g_fb_w = (int)g_fb_vinfo[0];
            g_fb_h = (int)g_fb_vinfo[1];
        }
    }
    size_t sz = (size_t)(g_fb_w * g_fb_h * 4 * 2);
    void *m = mmap(0, sz, 3 /* PROT_READ|PROT_WRITE */, 1 /* MAP_SHARED */, g_fb_fd, 0);
    if (m != (void *)-1) g_fb_map = (unsigned char *)m;
}

static int walkman_fb_post(void *fb_dev, const void *handle) {
    (void)fb_dev;
    if (!g_gr_mod || !handle) return -22;
    init_walkman_fb();
    if (!g_fb_map || g_fb_fd < 0) return 0;

    void *src = 0;
    if (g_gr_mod->lock(g_gr_mod, handle, 3 /* SW_READ_OFTEN */, 0, 0, g_fb_w, g_fb_h, &src) == 0 && src) {
        size_t frame_bytes = (size_t)(g_fb_w * g_fb_h * 4);
        unsigned char *dst = g_fb_map + (g_fb_buf ? frame_bytes : 0);
        memcpy(dst, src, frame_bytes);
        g_gr_mod->unlock(g_gr_mod, handle);

        g_fb_vinfo[5] = (uint32_t)(g_fb_buf ? g_fb_h : 0); /* yoffset */
        g_fb_vinfo[25] = 0; /* activate = FB_ACTIVATE_NOW */
        syscall(54 /* __NR_ioctl */, g_fb_fd, 0x4606 /* FBIOPAN_DISPLAY */, g_fb_vinfo);
        g_fb_buf ^= 1;
    }
    return 0;
}

static int wrapped_gr_open(const void *mod, const char *name, void **dev) {
    int r = g_orig_gr_open(mod, name, dev);
    if (r == 0 && name && strcmp(name, "fb0") == 0 && dev && *dev) {
        g_gr_mod = (const struct gralloc_mod_min *)mod;
        /* framebuffer_device_t::post is at offset 0x90 on ARM32 */
        void **post_slot = (void **)((char *)(*dev) + 0x90);
        *post_slot = (void *)walkman_fb_post;
    }
    return r;
}

int hw_get_module(const char *id, const void **module) {
    static int (*real_hw_get_module)(const char *, const void **) = 0;
    if (!real_hw_get_module) {
        void *h = dlopen("/system/lib/libhardware.so", 2);
        if (h) real_hw_get_module = dlsym(h, "hw_get_module");
    }
    if (!real_hw_get_module || real_hw_get_module == hw_get_module) return -2;
    int r = real_hw_get_module(id, module);
    if (r == 0 && id && strcmp(id, "gralloc") == 0 && module && *module) {
        struct gralloc_mod_min *gm = (struct gralloc_mod_min *)(*module);
        if (gm->methods && gm->methods->open && gm->methods->open != wrapped_gr_open) {
            g_orig_gr_open = gm->methods->open;
            g_wrapped_methods.open = wrapped_gr_open;
            gm->methods = &g_wrapped_methods;
        }
    }
    return r;
}

/* --- MediaTek DRVB bypass --- */
int sec_drv_base_check(void *a, void *b) { (void)a; (void)b; return 0; }
int sec_drv_info_update(void *a, void *b) { (void)a; (void)b; return 0; }
int drvb_error(void) { return 0; }
void drvb_crack_heap(void) {}
int drvb_f0(void) { return 0; }
int drvb_f1(void) { return 0; }
int drvb_f2(void) { return 0; }
int drvb_fc(void) { return 0; }
