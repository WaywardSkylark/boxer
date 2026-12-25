// SPDX-License-Identifier: GPL-2.0-or-later
// One invocation loads at most one map. Permanent hunk memory lives until exit.
#include "q_shared.h"
#include "qcommon.h"

// Legacy demo extensions accepted by common.c.
int demo_protocols[] = {67, 66, 0};
static cvar_t zero, protocol = {.integer = PROTOCOL_VERSION};
static cvar_t legacy = {.integer = PROTOCOL_LEGACY_VERSION};
cvar_t *com_journal = &zero, *com_protocol = &protocol, *com_legacyprotocol = &legacy;
fileHandle_t com_journalDataFile;
qboolean com_fullyInitialized = qtrue;

void QDECL Com_Error(int code, const char *format, ...) {
    va_list args;
    va_start(args, format);
    vfprintf(stderr, format, args);
    va_end(args);
    fputc('\n', stderr);
    exit(1);
}

void QDECL Com_Printf(const char *format, ...) {
    va_list args;
    va_start(args, format);
    vfprintf(stderr, format, args);
    va_end(args);
}

void QDECL Com_DPrintf(const char *format, ...) {}

void *Z_Malloc(int size) {
    void *memory = calloc(1, size ? size : 1);
    if (!memory) Com_Error(ERR_FATAL, "allocation failed");
    return memory;
}

void Z_Free(void *p) { free(p); }
char *CopyString(const char *s) { return strcpy(Z_Malloc(strlen(s)+1), s); }
void *Hunk_Alloc(int size, ha_pref pref) { return Z_Malloc(size); }
void *Hunk_AllocateTempMemory(int size) { return Z_Malloc(size); }
void Hunk_FreeTempMemory(void *p) { free(p); }
void Hunk_ClearTempMemory(void) {}

cvar_t *Cvar_Get(const char *name, const char *value, int flags) {
    static cvar_t vars[16];
    static int count;
    for (int i = 0; i < count; ++i)
        if (!strcmp(vars[i].name, name)) return &vars[i];
    if (count == ARRAY_LEN(vars)) Com_Error(ERR_FATAL, "too many cvars");
    cvar_t *var = &vars[count++];
    var->name = CopyString(name);
    var->string = CopyString(value);
    var->integer = atoi(value);
    var->value = atof(value);
    return var;
}

int Com_FilterPath(char *filter, char *name, int casesensitive) {
    Com_Error(ERR_FATAL, "unexpected filtered directory scan");
}
