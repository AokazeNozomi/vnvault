// One request per process. No quickjs-libc, module loader, console or OS API.
#include "quickjs.h"
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#ifdef __linux__
#include <linux/audit.h>
#include <linux/filter.h>
#include <linux/seccomp.h>
#include <sys/prctl.h>
#include <sys/resource.h>
#include <sys/syscall.h>
#include <stddef.h>
#include <unistd.h>

#define ALLOW(name) BPF_JUMP(BPF_JMP | BPF_JEQ | BPF_K, SYS_##name, 0, 1), \
                    BPF_STMT(BPF_RET | BPF_K, SECCOMP_RET_ALLOW)

static void isolate(void) {
#if defined(__x86_64__)
    const unsigned arch = AUDIT_ARCH_X86_64;
#elif defined(__aarch64__)
    const unsigned arch = AUDIT_ARCH_AARCH64;
#else
#error "Unsupported architecture for the worker syscall filter"
#endif
    const struct rlimit cpu = {3, 3}, memory = {128 << 20, 128 << 20};
    struct sock_filter code[] = {
        BPF_STMT(BPF_LD | BPF_W | BPF_ABS, offsetof(struct seccomp_data, arch)),
        BPF_JUMP(BPF_JMP | BPF_JEQ | BPF_K, arch, 1, 0),
        BPF_STMT(BPF_RET | BPF_K, SECCOMP_RET_KILL_PROCESS),
        BPF_STMT(BPF_LD | BPF_W | BPF_ABS, offsetof(struct seccomp_data, nr)),
        ALLOW(read), ALLOW(write), ALLOW(exit), ALLOW(exit_group),
        ALLOW(brk), ALLOW(mmap), ALLOW(munmap), ALLOW(mremap), ALLOW(madvise),
        ALLOW(futex), ALLOW(clock_gettime), ALLOW(gettimeofday), ALLOW(rt_sigreturn),
        BPF_STMT(BPF_RET | BPF_K, SECCOMP_RET_KILL_PROCESS),
    };
    struct sock_fprog prog = {sizeof(code) / sizeof(code[0]), code};
    if (setrlimit(RLIMIT_CPU, &cpu) || setrlimit(RLIMIT_AS, &memory) ||
        prctl(PR_SET_NO_NEW_PRIVS, 1, 0, 0, 0) ||
        prctl(PR_SET_SECCOMP, SECCOMP_MODE_FILTER, &prog)) _Exit(70);
}
#else
#error "The extension worker requires Linux seccomp"
#endif

#define MAX_LINE (8 << 20)
static char line[MAX_LINE + 2];
static clock_t started;

static int interrupted(JSRuntime *rt, void *unused) {
    return clock() - started > 2 * CLOCKS_PER_SEC;
}

static JSValue receive(JSContext *ctx) {
    if (!fgets(line, sizeof(line), stdin)) _Exit(71);
    size_t len = strlen(line);
    if (len == 0 || len > MAX_LINE || line[len-1] != '\n') _Exit(72);
    return JS_ParseJSON(ctx, line, len, "<rpc>");
}

static void send_value(JSContext *ctx, char kind, JSValueConst value) {
    JSValue json = JS_JSONStringify(ctx, value, JS_UNDEFINED, JS_UNDEFINED);
    if (JS_IsException(json) || !JS_IsString(json)) _Exit(73);
    size_t len;
    const char *text = JS_ToCStringLen(ctx, &len, json);
    if (!text || len > MAX_LINE) _Exit(74);
    fputc(kind, stdout);
    fwrite(text, 1, len, stdout);
    fputc('\n', stdout);
    fflush(stdout);
    JS_FreeCString(ctx, text);
    JS_FreeValue(ctx, json);
}

static JSValue call(JSContext *ctx, JSValueConst self, int argc, JSValueConst *args) {
    if (argc != 1) _Exit(75);
    send_value(ctx, '?', args[0]);
    return receive(ctx);
}

int main(void) {
    // Initialize stdio buffers before denying stat/open.
    setvbuf(stdin, NULL, _IOFBF, 65536);
    setvbuf(stdout, NULL, _IOFBF, 65536);
    started = clock();
    JSRuntime *rt = JS_NewRuntime();
    if (!rt) return 76;
    JS_SetMemoryLimit(rt, 64 << 20);
    JS_SetMaxStackSize(rt, 512 << 10);
    JS_SetInterruptHandler(rt, interrupted, NULL);
    JSContext *ctx = JS_NewContext(rt);
    if (!ctx) return 77;
    JSValue global = JS_GetGlobalObject(ctx);
    JS_SetPropertyStr(ctx, global, "bridge", JS_NewCFunction(ctx, call, "bridge", 1));
    isolate();
    JSValue script = receive(ctx);
    if (!JS_IsString(script)) _Exit(78);
    size_t len;
    const char *source = JS_ToCStringLen(ctx, &len, script);
    if (!source) _Exit(79);
    JSValue value = JS_Eval(ctx, source, len, "<extension>", JS_EVAL_TYPE_GLOBAL | JS_EVAL_FLAG_STRICT);
    if (JS_IsException(value)) _Exit(80);
    send_value(ctx, '!', value);
    _Exit(0);
}
