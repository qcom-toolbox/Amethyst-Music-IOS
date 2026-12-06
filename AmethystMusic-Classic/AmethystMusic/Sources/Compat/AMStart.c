// AMStart.c — the program entry point (what crt1.o provides; current SDKs don't ship one for
// 32-bit ARM). Device builds only: linked with -e start, so the binary has an LC_UNIXTHREAD
// entry that every iPhone OS version understands (LC_MAIN is iOS 6+).
#if AM_CLASSIC_RUNTIME && defined(__arm__)

#include <mach-o/loader.h>

__attribute__((used)) int NXArgc;
__attribute__((used)) const char **NXArgv;
__attribute__((used)) const char **environ;
__attribute__((used)) const char *__progname;

extern const struct mach_header _mh_execute_header;
extern int main(int argc, const char **argv, const char **envp, const char **apple);
extern void exit(int) __attribute__((noreturn));

/// dyld hands these to libSystem's initializer (it reads this section, or falls back to the
/// exported symbols above on older systems).
struct AMProgramVars {
    const void *mh;
    int *NXArgcPtr;
    const char ***NXArgvPtr;
    const char ***environPtr;
    const char **__prognamePtr;
};
__attribute__((used, section("__DATA,__program_vars")))
static struct AMProgramVars gProgramVars = {&_mh_execute_header, &NXArgc, &NXArgv, &environ, &__progname};

__attribute__((used, noreturn)) void am_start_c(int argc, const char **argv) {
    NXArgc = argc;
    NXArgv = argv;
    const char **envp = argv + argc + 1;
    environ = envp;
    const char *name = argv[0] ? argv[0] : "";
    for (const char *p = name; *p; p++) if (*p == '/') name = p + 1;
    __progname = name;
    const char **apple = envp;
    while (*apple) apple++;
    apple++;
    exit(main(argc, argv, envp, apple));
}

// Kernel/dyld enter here with sp -> argc, argv[0..], NULL, envp[..], NULL, apple[..].
__asm__(
    ".text\n"
    ".arm\n"
    ".globl start\n"
    ".align 2\n"
    "start:\n"
    "    ldr   r0, [sp]\n"        // argc
    "    add   r1, sp, #4\n"      // argv
    "    bic   sp, sp, #7\n"      // 8-byte stack alignment (AAPCS)
    "    blx   _am_start_c\n"
    "    trap\n"
);

#endif
