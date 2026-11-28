#include <dlfcn.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>

int main(int argc, char **argv) {
    if (argc < 5) {
        fprintf(stderr, "Usage: probe libmono managed-directory assembly user-string-token...\n");
        return 2;
    }
    void *library = dlopen(argv[1], RTLD_NOW | RTLD_LOCAL);
    if (!library) {
        fprintf(stderr, "Cannot load Mono: %s\n", dlerror());
        return 1;
    }
    void (*set_path)(const char *) = dlsym(library, "mono_set_assemblies_path");
    void *(*jit_init)(const char *, const char *) = dlsym(library, "mono_jit_init_version");
    void *(*assembly_open)(void *, const char *) = dlsym(library, "mono_domain_assembly_open");
    void *(*get_image)(void *) = dlsym(library, "mono_assembly_get_image");
    void *(*load_string)(void *, void *, uint32_t) = dlsym(library, "mono_ldstr");
    char *(*to_utf8)(void *) = dlsym(library, "mono_string_to_utf8");
    void (*mono_free)(void *) = dlsym(library, "mono_free");
    void (*jit_cleanup)(void *) = dlsym(library, "mono_jit_cleanup");
    if (!set_path || !jit_init || !assembly_open || !get_image || !load_string || !to_utf8 || !mono_free || !jit_cleanup) {
        fprintf(stderr, "Required Mono embedding functions are unavailable.\n");
        return 1;
    }
    setenv("MONO_PATH", argv[2], 1);
    set_path(argv[2]);
    void *domain = jit_init("ControllerPatchProbe", "v4.0.30319");
    if (!domain) {
        fprintf(stderr, "Cannot initialize Mono.\n");
        return 1;
    }
    void *assembly = assembly_open(domain, argv[3]);
    if (!assembly) {
        fprintf(stderr, "Cannot load game assembly.\n");
        return 1;
    }
    void *image = get_image(assembly);
    for (int i = 4; i < argc; ++i) {
        uint32_t token = (uint32_t)strtoul(argv[i], NULL, 0);
        void *managed = load_string(domain, image, token & 0x00ffffff);
        if (!managed) {
            fprintf(stderr, "Cannot load user string %s.\n", argv[i]);
            return 1;
        }
        char *string = to_utf8(managed);
        if (!string) {
            fprintf(stderr, "Cannot convert user string %s.\n", argv[i]);
            return 1;
        }
        puts(string);
        mono_free(string);
    }
    jit_cleanup(domain);
    return 0;
}
