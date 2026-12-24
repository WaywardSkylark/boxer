// SPDX-License-Identifier: GPL-2.0-or-later
#include "vm_local.h"

int input(const char *, unsigned char *, int);
int begin_calls(unsigned char *, int);
void arguments(int, int *);
void answer(int, int, int);
int trap(int *);

vm_t *currentVM;
void VM_Debug(int level) {}
void *Hunk_AllocDebug(int size, ha_pref preference, char *label, char *file, int line) { return calloc(1,size); }
void Com_Error(int code, const char *fmt, ...) { fprintf(stderr,"%s\n",fmt); exit(7); }

static intptr_t syscall_stub(intptr_t *args) {
    int a[16];
    for(int i=0;i<16;i++) a[i]=args[i];
    return trap(a);
}

// Trusted inputs only. Malformed fixtures run exclusively in Odin.
int main(int argc,char **argv) {
    static unsigned char buf[1<<20];
    if (argc!=2) return 1;
    input(argv[1],buf,sizeof buf);
    vmHeader_t *h=(vmHeader_t *)buf;
    vm_t vm={0};
    currentVM=&vm;
    vm.codeLength=h->codeLength;
    vm.instructionCount=h->instructionCount;
    vm.instructionPointers=calloc(vm.instructionCount,sizeof(intptr_t));
    int size=1;
    while (size<h->dataLength+h->litLength+h->bssLength) size*=2;
    vm.dataBase=calloc(1,size+4);
    memcpy(vm.dataBase,buf+h->dataOffset,h->dataLength+h->litLength);
    vm.dataMask=size-1;
    vm.programStack=size;
    vm.stackBottom=size-PROGRAM_STACK_SIZE;
    vm.systemCall=syscall_stub;
    VM_PrepareInterpreter(&vm,h);
    int count=begin_calls(vm.dataBase,size);
    for(int i=0;i<count;i++) {
        int args[13];
        arguments(i,args);
        int result=VM_CallInterpreted(&vm,args);
        answer(i,result,vm.breakCount);
    }
    return 0;
}
#include "vm-copy.inc"
