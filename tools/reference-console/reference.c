// SPDX-License-Identifier: GPL-2.0-or-later
// Link the pinned console sources. The host supplies memory, error handling
// and a pair of synthetic in-memory scripts. No engine filesystem is used.
#include "cmd.c"
#include <setjmp.h>

extern cvar_t *cvar_vars, cvar_indexes[];
extern int cvar_modifiedFlags;
cvar_t *com_sv_running, *com_cl_running;
qboolean com_errorEntered;
static jmp_buf recover;
static FILE *archive, *messages;
static int step;

void *Z_Malloc(int n) { return calloc(1,n); }
void *S_Malloc(int n) { return calloc(1,n); }
void Z_Free(void *p) { free(p); }
char *CopyString(const char *s) { return strdup(s); }
void QDECL Com_Error(int kind,const char *fmt,...) { longjmp(recover,kind+1); }
void QDECL Com_Printf(const char *fmt,...) {
    va_list args;
    va_start(args,fmt);
    vfprintf(messages,fmt,args);
    va_end(args);
}
void QDECL Com_DPrintf(const char *fmt,...) {}
void Field_CompleteCommand(char *s,qboolean a,qboolean b) {}
void Field_CompleteFilename(const char *d,const char *e,char *f,qboolean a,qboolean b) {}
int Com_Filter(char *a,char *b,int c) { abort(); }
qboolean SV_GameCommand(void) { return qfalse; }
qboolean CL_GameCommand(void) { return qfalse; }
qboolean UI_GameCommand(void) { return qfalse; }
void CL_ForwardCommandToServer(const char *s) { printf("forward\t%d\t%s\n",step,s); }
int FS_Write(const void *p,int n,fileHandle_t f) {
    if (fwrite(p,1,n,archive)!=(size_t)n) abort();
    return n;
}
long FS_ReadFile(const char *name,void **buf) {
    const char *s = !strcmp(name,"a.cfg") ? "record a;execq b.cfg;record end" :
                    !strcmp(name,"b.cfg") ? "wait 2;record b;seta fromFile yes" : NULL;
    *buf = s ? strdup(s) : NULL;
    return s ? (long)strlen(s) : -1;
}
void FS_FreeFile(void *buf) { free(buf); }

static void record(void) {
    printf("args\t%d\t%d",step,Cmd_Argc());
    for(int i=0;i<Cmd_Argc();i++) printf("|%s",Cmd_Argv(i));
    puts("");
}

static void apply(char *line) {
    char *op=strsep(&line,"\t"), *name=strsep(&line,"\t"), *flags=strsep(&line,"\t");
    if (!line || !flags || !name) abort();
    int bits=(int)strtoul(flags,NULL,10);
    for(char *p=line;*p;p++) if(*p=='~') *p='\n';
    if (!strcmp(op,"get")) Cvar_Get(name,line,bits);
    else if (!strcmp(op,"set")) Cvar_Set(name,line);
    else if (!strcmp(op,"numeric")) Cvar_SetValue(name,(float)atof(line));
    else if (!strcmp(op,"describe")) Cvar_SetDescription(Cvar_Get(name,"",0),line);
    else if (!strcmp(op,"safe")) Cvar_SetSafe(name,line);
    else if (!strcmp(op,"vm")) {
        vmCvar_t vm;
        Cvar_Register(&vm,name,line,bits);
        printf("vm\t%d\t%d %d %s\n",step,vm.handle,vm.modificationCount,vm.string);
    }
    else if (!strcmp(op,"range")) Cvar_CheckRange(Cvar_Get(name,line,0),-2,8,bits);
    else if (!strcmp(op,"restart")) Cvar_Restart(bits);
    else if (!strcmp(op,"cheats")) Cvar_SetCheatState();
    else if (!strcmp(op,"insert")) Cbuf_InsertText(line);
    else if (!strcmp(op,"add")) Cbuf_AddText(line);
    else if (!strcmp(op,"run")) { Cbuf_AddText(line); Cbuf_Execute(); }
    else if (!strcmp(op,"info")) {
        printf("info\t%d\t%s\n",step,Cvar_InfoString(bits));
        printf("big\t%d\t%s\n",step,Cvar_InfoString_Big(bits));
    }
    else if (!strcmp(op,"archive")) Cvar_WriteVariables(1);
    else abort();
}

int main(int argc,char **argv) {
    if(argc!=4) return 2;
    FILE *in=fopen(argv[1],"r");
    archive=fopen(argv[2],"wb");
    messages=fopen(argv[3],"wb");
    if(!in || !archive || !messages) return 2;
    Cbuf_Init(); Cmd_Init(); Cvar_Init(); Cmd_AddCommand("record",record);
    static char line[140000];
    while(fgets(line,sizeof line,in)) {
        line[strcspn(line,"\n")]=0;
        step++;
        int code=setjmp(recover);
        if(!code) apply(line);
        printf("state\t%d\t%d %d %d %u\n",step,code,cmd_wait,cmd_text.cursize,(unsigned)cvar_modifiedFlags);
        for(cvar_t *v=cvar_vars;v;v=v->next) {
            unsigned bits;
            memcpy(&bits,&v->value,sizeof bits);
            printf("var\t%d\t%td %s %u %d %d %08x [%s][%s]%c%s\n",step,
                v-cvar_indexes,v->name,(unsigned)Cvar_Flags(v->name),v->modificationCount,
                v->integer,bits,v->string,v->resetString,v->latchedString?'+':'-',v->latchedString?:"");
        }
    }
    if(ferror(in)||fclose(archive)||fclose(messages)||fflush(stdout)) return 1;
    return 0;
}
