// SPDX-License-Identifier: GPL-2.0-or-later
#ifdef BOT_AI
#include "botlib/be_ai_char.c"
#include "botlib/be_ai_weight.h"
#include "botlib/be_ai_weap.h"
#include "botlib/be_ai_chat.h"
#else
#include "qcommon/q_shared.h"
#include "botlib/botlib.h"
#include "botlib/l_script.h"
#include "botlib/l_precomp.h"
#endif
#include <strings.h>

botlib_import_t botimport;
static struct { char name[256]; char *text; int size; } files[1024];
static int count, failed;
void *GetMemory(unsigned long n) { return calloc(1,n); }
void *GetClearedMemory(unsigned long n) { return calloc(1,n); }
void *GetClearedHunkMemory(unsigned long n) { return calloc(1,n); }
void FreeMemory(void *p) { free(p); }
void QDECL Com_Printf(const char *fmt,...) {}
void QDECL Com_Error(int code,const char *fmt,...) { abort(); }
static void QDECL message(int type,char *fmt,...) {
    if(type!=PRT_ERROR) return;
    failed=1;
    va_list args;
    va_start(args,fmt);
    vfprintf(stderr,fmt,args);
    va_end(args);
}
static int lookup(const char *name,fileHandle_t *f,fsMode_t mode) {
    if(!strncasecmp(name,"botfiles/",9)) name+=9;
    for(int i=0;i<count;i++) if(!strcasecmp(name,files[i].name)) {
        *f=i+1;
        return files[i].size;
    }
    *f=0;
    return -1;
}
static int read_file(void *p,int n,fileHandle_t f) {
    if(f<1||f>count||n!=files[f-1].size) abort();
    memcpy(p,files[f-1].text,n);
    return n;
}
static void close_file(fileHandle_t f) {}
static void record(token_t *t) {
    unsigned bits=0;
    if(t->type==TT_NUMBER) memcpy(&bits,&t->floatvalue,4);
    printf("%d %d %lu %u ",t->type,t->subtype,t->type==TT_NUMBER?t->intvalue:0UL,bits);
    for(unsigned char *s=(unsigned char *)t->string;*s;s++) printf("%02x",*s);
    puts("");
}
#ifdef BOT_AI
#include "ai.inc"
#endif
int main(void) {
    botimport.Print=message;
    botimport.FS_FOpenFile=lookup;
    botimport.FS_Read=read_file;
    botimport.FS_FCloseFile=close_file;
    int targets; if(scanf("%d",&targets)!=1) abort();
    while(count<1024 && scanf("%255s %d",files[count].name,&files[count].size)==2) {
        int n=files[count].size;
        if(getchar()!='\n'||n<0||n>4194304) abort();
        files[count].text=calloc(n+1,1);
        if(fread(files[count].text,1,n,stdin)!=(size_t)n) abort();
        count++;
    }
    if(targets<0||targets>count) abort();
#ifdef BOT_AI
    test_ai();
#else
    for(int i=0;i<targets;i++) {
        char *name=files[i].name;
        token_t t;
        printf("raw %s\n",name);
        failed=0;
        script_t *script=LoadScriptFile(name);
        if(!script) abort();
        while(PS_ReadToken(script,&t)) record(&t);
        FreeScript(script);
        puts(failed?"error":"end");
        printf("pc %s\n",name);
        failed=0;
        source_t *src=LoadSourceFile(name);
        if(!src) abort();
        while(PC_ReadToken(src,&t)) record(&t);
        FreeSource(src);
        puts(failed?"error":"end");
    }
#endif
    for(int i=0;i<count;i++) free(files[i].text);
}
