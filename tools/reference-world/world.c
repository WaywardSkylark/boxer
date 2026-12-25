// SPDX-License-Identifier: GPL-2.0-or-later
// Include the engine implementation for its private search path and file handles.
#include "files.c"
#include "cm_local.h"
#include "cm_patch.h"
#include <sys/mman.h>
#include <limits.h>

static cvar_t base = {.string = "baseq3"};
cvar_t *com_basegame = &base;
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

static void search_order(void) {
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
}

static void file_record(const char *name) {
    fileHandle_t h;
    long size = FS_FOpenFileRead(name, &h, qfalse);
    if (!h) {
        printf("file\t%s\tmissing\n", name);
        return;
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
    unsigned sum;
    if (!fsh[h].zipFile && size) {
        void *data = mmap(NULL, size, PROT_READ, MAP_PRIVATE,
                          fileno(fsh[h].handleFiles.file.o), 0);
        if (data == MAP_FAILED) Com_Error(ERR_FATAL, "mapping failed");
        sum = Com_BlockChecksum(data, size);
        munmap(data, size);
    } else {
        void *data = Z_Malloc(size);
        if (FS_Read(data, size, h) != size) Com_Error(ERR_FATAL, "short read");
        sum = Com_BlockChecksum(data, size);
        Z_Free(data);
    }
    FS_FCloseFile(h);
    printf("file\t%s\t%s %ld %08x\n", name, source, size, sum);
}

static void batch(void) {
    char line[4096];
    search_order();
    printf("loaded\tnames\t%s\n", FS_LoadedPakNames());
    printf("loaded\tsums\t%s\n", FS_LoadedPakChecksums());
    while (fgets(line, sizeof line, stdin)) {
        line[strcspn(line, "\n")] = 0;
        char *name = line + 2;
        if (line[0] == 'F') file_record(name);
        else if (line[0] == 'D') {
            char *ext = strchr(name, '\t');
            if (ext) *ext++ = 0;
            int count;
            char **list = FS_ListFiles(name, ext, &count);
            printf("directory\t%s\t%d\n", name, count);
            for (int i = 0; i < count; i++) printf("entry\t%d\t%s\n", i, list[i]);
            FS_FreeFileList(list);
        } else Com_Error(ERR_FATAL, "bad request");
    }
    printf("referenced\tnames\t%s\n", FS_ReferencedPakNames());
    printf("referenced\tsums\t%s\n", FS_ReferencedPakChecksums());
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

#include "cases.h"

int main(int argc, char **argv) {
    int trace = argc == 6 && (!strcmp(argv[1], "collision") || !strcmp(argv[1], "points") || !strcmp(argv[1],"suite") || !strcmp(argv[1],"geometry") || !strcmp(argv[1],"handle"));
    int scan = argc >= 4 && !strcmp(argv[1], "batch");
    int names = argc == 4 && !strcmp(argv[1], "names");
    if (!trace && !scan && !names && !(argc >= 5 && !strcmp(argv[1], "files"))) {
        fprintf(stderr, "usage: %s collision ROOT MAP SEED COUNT\n"
                        "       %s files ROOT FEED NAME...\n", argv[0], argv[0]);
        return 2;
    }
    for (int i = 3; i < argc; ++i)
        if (strpbrk(argv[i], "\r\n\t")) Com_Error(ERR_FATAL, "invalid field");
    static cvar_t debug;
    fs_debug = &debug;
    fs_checksumFeed = trace ? 0 : (int)number(argv[3]);
    if (scan) {
        for (int i = 4; i < argc && fs_numServerPaks < MAX_SEARCH_PATHS; i++)
            fs_serverPaks[fs_numServerPaks++] = atoi(argv[i]);
    }
    FS_AddGameDirectory(argv[2], "baseq3");
    if (trace && !strcmp(argv[1], "points")) points(argv[3],number(argv[4]),number(argv[5]));
    else if (trace && strcmp(argv[1],"collision")) suite(argv[3],number(argv[4]),number(argv[5]),argv[1]);
    else if (trace) collision(argv[3], number(argv[4]), number(argv[5]));
    else if (names) {
        for (searchpath_t *s = fs_searchpaths; s; s = s->next)
            if (s->pack)
                for (int i = 0; i < s->pack->numfiles; ++i)
                    puts(s->pack->buildBuffer[i].name);
    } else if (scan) {
        FS_ReorderPurePaks();
        batch();
    } else {
        search_order();
        for (int i = 4; i < argc; ++i) file_record(argv[i]);
        printf("pure\treferenced\t%s\n", FS_ReferencedPakPureChecksums());
    }
    return fflush(stdout) || ferror(stdout);
}
