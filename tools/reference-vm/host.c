// SPDX-License-Identifier: GPL-2.0-or-later
// Common fixture for both interpreters. No file, renderer or network services.
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>

static enum { GAME, CGAME, UI, SEEDED, BENCH } mode;
static unsigned char *image;
static int capacity, calls, token;
static clock_t start;

int input(const char *name, unsigned char *buf, int size) {
    mode = !strcmp(name,"qagame") ? GAME : !strcmp(name,"cgame") ? CGAME :
           !strcmp(name,"ui") ? UI : !strcmp(name,"bench") ? BENCH : SEEDED;
    int n = fread(buf,1,size,stdin);
    if (n < 32 || !feof(stdin)) exit(2);
    return n;
}

static void *span(int offset, int n) {
    if (offset < 0 || n < 0 || offset > capacity-n) {
        fprintf(stderr,"bad host range on call %d\n",calls);
        exit(3);
    }
    return image+offset;
}

int begin_calls(unsigned char *data, int size) {
    image=data;
    capacity=size;
    start=clock();
    return mode==BENCH ? 1 : mode==SEEDED ? 512 : 3;
}

void arguments(int i, int *args) {
    memset(args,0,13*sizeof(int));
    if (mode==SEEDED) {
        uint32_t x=0x9321u + i*2654435761u;
        args[0]=x;
        args[1]=(x*1664525u+1013904223u) | 1;
    } else if (mode==BENCH) {
        args[0]=2000000;
    } else {
        args[0]=i ? (mode==UI ? 5 : mode==CGAME ? 3 : 8) : (mode==UI);
        args[1]=i*16;
    }
}

void answer(int i, int result, int breaks) {
    printf("return\t%d\t%08x %d\n",i,(unsigned)result,breaks);
    if (mode==BENCH)
        fprintf(stderr,"cpu seconds %.6f\n",(double)(clock()-start)/CLOCKS_PER_SEC);
}

int trap(int *a) {
    int op=a[0], result=0;
    if (++calls>100000) exit(4);
    if (mode==SEEDED) {
        result=a[1]^0x13579bdf;
    } else if (op==(mode==UI ? 0 : 1)) {
        fprintf(stderr,"error trap at call %d\n",calls);
        exit(5);
    } else if (op==100 || op==101 || op==102) {
        void *dst=span(a[1],a[3]);
        if (op==100) memset(dst,a[2],a[3]);
        if (op==101) memmove(dst,span(a[2],a[3]),a[3]);
        if (op==102) {
            const char *s=span(a[2],1);
            if (!memchr(s,0,capacity-a[2])) exit(6);
            strncpy(dst,s,a[3]);
        }
        result=a[1];
    } else if (mode==GAME && op==37) {
        static const char *tokens[]={"{","classname","worldspawn","}"};
        result=token<4;
        snprintf(span(a[1],a[2]),a[2],"%s",result ? tokens[token++] : "");
    } else if ((mode==GAME && (op==7 || op==19)) ||
               (mode==CGAME && op==6) || (mode==UI && op==5)) {
        memset(span(a[2],a[3]),0,a[3]);
    } else if (mode==CGAME && op==50) {
        int *state=span(a[1],1024*4+16000+4);
        memset(state,0,1024*4+16000+4);
        state[20]=1;
        strcpy((char *)(state+1024)+1,"baseq3-1");
    } else if (mode==CGAME && op==51) {
        memset(span(a[1],4),0,4);
        memset(span(a[2],4),0,4);
    } else if (op==(mode==UI ? 13 : 10)) {
        if (a[2]) memset(span(a[2],4),0,4);
        result=-1;
    }
    printf("trap\t%d\t",calls);
    for(int j=0;j<16;j++) printf("%08x ",(unsigned)a[j]);
    printf("%08x\n",(unsigned)result);
    return result;
}
