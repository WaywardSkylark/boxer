// Include the engine implementation for its private search path and file handles.
#include "files.c"
#include "cm_local.h"
#include "cm_patch.h"
#include <limits.h>
#include <stdint.h>

static unsigned bits(float f) {
    uint32_t n;
    memcpy(&n, &f, sizeof n);
    return n;
}

static unsigned number(const char *s) {
    char *end;
    unsigned long n = strtoul(s, &end, 10);
    if (!*s || *end || *s == '-' || n > UINT32_MAX)
        Com_Error(ERR_FATAL, "invalid unsigned number: %s", s);
    return n;
}

static void files(int count, char **names) {
    int rank = 0;
    for (searchpath_t *s = fs_searchpaths; s; s = s->next) {
        pack_t *p = s->pack;
        if (p)
            printf("search\t%d\t%s/%s.pk3 %d %d %d\n", rank++, p->pakGamename,
                   p->pakBasename, p->numfiles, p->checksum, p->pure_checksum);
        else
            printf("search\t%d\tdir %s\n", rank++, s->dir->gamedir);
    }
    printf("pure\tloaded\t%s\n", FS_LoadedPakPureChecksums());
    for (int i = 0; i < count; ++i) {
        fileHandle_t h;
        long size = FS_FOpenFileRead(names[i], &h, qfalse);
        if (!h) {
            printf("file\t%s\tmissing\n", names[i]);
            continue;
        }
        if (size < 0 || size > INT_MAX) Com_Error(ERR_FATAL, "invalid file size");
        const char *source = "loose";
        if (fsh[h].zipFile) {
            // With uniqueFILE false, the open file borrows its pak's zip handle.
            searchpath_t *s = fs_searchpaths;
            while (s && (!s->pack || s->pack->handle != fsh[h].handleFiles.file.z))
                s = s->next;
            if (!s) Com_Error(ERR_FATAL, "unknown pak handle");
            source = s->pack->pakBasename;
        }
        void *data = Z_Malloc(size);
        if (FS_Read(data, size, h) != size) Com_Error(ERR_FATAL, "short read");
        FS_FCloseFile(h);
        printf("file\t%s\t%s %ld %08x\n", names[i], source, size,
               Com_BlockChecksum(data, size));
        Z_Free(data);
    }
    printf("pure\treferenced\t%s\n", FS_ReferencedPakPureChecksums());
}

static float coordinate(uint32_t *seed, float low, float high) {
    *seed = *seed * 1664525u + 1013904223u;
    return low + (high - low) * ((*seed >> 8) * 0x1p-24f);
}

static void vector(const vec3_t v) {
    printf(" %08x %08x %08x", bits(v[0]), bits(v[1]), bits(v[2]));
}

static void collision(const char *map, uint32_t seed, unsigned count) {
    int checksum;
    CM_LoadMap(map, qfalse, &checksum);
    vec3_t low, high;
    CM_ModelBounds(0, low, high);
    cPatch_t **patches = Z_Malloc(cm.numSurfaces * sizeof *patches);
    int n = 0;
    for (int i = 0; i < cm.numSurfaces; ++i)
        if (cm.surfaces[i]) patches[n++] = cm.surfaces[i];
    printf("map\t%s\t%d %u %u %d\n", map, checksum, seed, count, n);

    vec3_t mins = {-15, -15, -24}, maxs = {15, 15, 32};
    const char *shape[] = {"point", "box", "capsule"};
    int mask = CONTENTS_SOLID | CONTENTS_PLAYERCLIP;
    unsigned changed = 0;
    for (unsigned i = 0; i < count; ++i) {
        vec3_t a, b;
        int kind = i % 3;
        float *lo = kind ? mins : NULL, *hi = kind ? maxs : NULL;
        // Alternate full world samples and chords across expanded patch bounds.
        cPatch_t *patch = n && (i & 1) ? patches[(i / 2) % n] : NULL;
        for (int j = 0; j < 3; ++j) {
            float l = patch ? patch->pc->bounds[0][j] - 48 : low[j];
            float h = patch ? patch->pc->bounds[1][j] + 48 : high[j];
            a[j] = coordinate(&seed, l, h);
            b[j] = coordinate(&seed, l, h);
        }
        if (patch) {
            int axis = (i / 6) % 3;
            a[axis] = patch->pc->bounds[(i / 18) % 2][axis] + ((i / 18) % 2 ? 48 : -48);
            b[axis] = patch->pc->bounds[0][axis] + patch->pc->bounds[1][axis] - a[axis];
        }
        trace_t t;
        CM_BoxTrace(&t, a, b, lo, hi, 0, mask, kind == 2);
        if (patch) {
            trace_t flat;
            cm_noCurves->integer = 1;
            CM_BoxTrace(&flat, a, b, lo, hi, 0, mask, kind == 2);
            cm_noCurves->integer = 0;
            changed += t.fraction != flat.fraction || t.startsolid != flat.startsolid
                       || t.allsolid != flat.allsolid;
        }
        printf("%s\t%u\t%d", shape[kind], i, CM_PointContents(a, 0));
        vector(a);
        vector(b);
        printf(" %d %d %08x", t.allsolid, t.startsolid, bits(t.fraction));
        vector(t.endpos);
        vector(t.plane.normal);
        printf(" %08x %u %u %d %d %d\n", bits(t.plane.dist), t.plane.type,
               t.plane.signbits, t.surfaceFlags, t.contents, t.entityNum);
    }
    printf("curves\tchanged\t%u\n", changed);
    Z_Free(patches);
}

int main(int argc, char **argv) {
    int trace = argc == 6 && !strcmp(argv[1], "collision");
    if (!trace && !(argc >= 5 && !strcmp(argv[1], "files"))) {
        fprintf(stderr, "usage: %s collision ROOT MAP SEED COUNT\n"
                        "       %s files ROOT FEED NAME...\n", argv[0], argv[0]);
        return 2;
    }
    for (int i = 3; i < argc; ++i)
        if (strpbrk(argv[i], "\r\n\t")) Com_Error(ERR_FATAL, "invalid field");
    static cvar_t debug;
    fs_debug = &debug;
    fs_checksumFeed = trace ? 0 : (int)number(argv[3]);
    FS_AddGameDirectory(argv[2], "baseq3");
    if (trace) collision(argv[3], number(argv[4]), number(argv[5]));
    else files(argc - 4, argv + 4);
    return fflush(stdout) || ferror(stdout);
}
