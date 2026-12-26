// SPDX-License-Identifier: GPL-2.0-or-later
#include "msg.c"
#include "channel.inc"

cvar_t *cl_shownet;
void Com_Error(int code, const char *fmt, ...) { abort(); }
void Com_Printf(const char *fmt, ...) {}
int Sys_Milliseconds(void) { return 0; }

// Negative child indices encode leaves, including the unused NYT symbol.
static int tree(node_t *n, int *next) {
    if (n->symbol != INTERNAL_NODE) return -1 - n->symbol;
    int l = tree(n->left, next);
    int r = tree(n->right, next);
    printf("    {%d, %d},\n", l, r);
    return (*next)++;
}
static void tables(void) {
    puts("// SPDX-License-Identifier: GPL-2.0-or-later");
    puts("// Portions adapted from Quake III Arena. Copyright (C) 1999-2005 Id Software, Inc.");
    puts("package protocol\n\n// From MSG_initHuffman via reference-protocol tables.\n@(private)\n@(rodata)\nCODES := [256]struct {bits: u16, width: int} {");
    for(int i=0;i<256;i++) {
        byte buf[4]={0};
        int bit=0;
        Huff_offsetTransmit(&msgHuff.compressor,i,buf,&bit,32);
        printf("    {%d, %d},\n",buf[0]+256*buf[1],bit);
    }
    puts("}\n\n@(private)\n@(rodata)\nTREE := [256][2]int {");
    int next=0;
    tree(msgHuff.decompressor.tree,&next);
    puts("}");
}

#include <stdint.h>
static uint32_t seed = 0x23109;
static uint32_t next(void) { return seed = seed*1664525u + 1013904223u; }
static void states(void *old, void *target, int size, int k) {
    uint32_t *a=old, *b=target;
    for (int i=0; i<size/4; i++) {
        a[i]=next();
        uint32_t v=next();
        b[i]=k%11==0 || (v>>29)<k%8 ? a[i] : (v>>28)==15 ? 0 : v;
    }
}
static void hex(const void *data, int n) {
    const byte *p=data;
    const char *d="0123456789abcdef";
    for (int i=0;i<n;i++) { putchar(d[p[i]>>4]); putchar(d[p[i]&15]); }
}
static void wire(msg_t *m) {
    if (m->overflowed) abort();
    hex(m->data,m->cursize);
    putchar(' ');
    MSG_BeginReading(m);
}

static void messages(void) {
    for(int k=0;k<100000;k++) {
        byte buffer[2048]={0};
        msg_t m;
        MSG_Init(&m,buffer,sizeof(buffer));
        if (k<40000) {
            printf("bits\t%d\t",k);
            int w=k%63-31;
            if (!w) w=32;
            MSG_WriteBits(&m,next(),w);
            MSG_WriteBits(&m,next(),32);
            wire(&m);
            int out[2];
            out[0]=MSG_ReadBits(&m,w);
            out[1]=MSG_ReadBits(&m,32);
            hex(out,sizeof(out));
        } else if (k<60000) {
            printf("command\t%d\t",k);
            usercmd_t a,b,c;
            states(&a,&b,sizeof(a),k);
            int key=next();
            b.serverTime=a.serverTime+(int[]){0,1,255,256,-1,900}[k%6];
            if (k%7==1) b.forwardmove=-128;
            MSG_WriteDeltaUsercmdKey(&m,key,&a,&b);
            wire(&m);
            MSG_ReadDeltaUsercmdKey(&m,key,&a,&c);
            hex(&c,sizeof(c));
        } else if (k<80000) {
            printf("entity\t%d\t",k);
            entityState_t a,b,c;
            states(&a,&b,sizeof(a),k);
            a.number=b.number=k%1024;
            if (k%11) b.origin[0]=(float[]){0,-0.0f,-4096,4095,4096,-4097,0.5f}[k%7];
            MSG_WriteDeltaEntity(&m,&a,k%13?&b:NULL,qtrue);
            wire(&m);
            int num=MSG_ReadBits(&m,10);
            MSG_ReadDeltaEntity(&m,&a,&c,num);
            hex(&c,sizeof(c));
        } else {
            printf("player\t%d\t",k);
            playerState_t a,b,c;
            states(&a,&b,sizeof(a),k);
            if(k%11) b.origin[0]=(float[]){0,-0.0f,-4096,4095,4096,-4097,0.5f}[k%7];
            MSG_WriteDeltaPlayerstate(&m,&a,&b);
            wire(&m);
            MSG_ReadDeltaPlayerstate(&m,&a,&c);
            hex(&c,sizeof(c));
        }
        if(m.readcount>m.cursize) abort();
        putchar('\n');
    }
}

const char *NET_AdrToString(netadr_t a) { return ""; }
static netchan_t receiver;
static int complete;
void NET_SendPacket(netsrc_t sock,int length,const void *data,netadr_t to) {
    msg_t m;
    byte buf[MAX_MSGLEN+4];
    MSG_Init(&m,buf,sizeof(buf));
    memcpy(buf,data,length);
    m.cursize=length;
    hex(data,length);
    putchar(' ');
    if (Netchan_Process(&receiver,&m)) {
        hex(buf+m.readcount,m.cursize-m.readcount);
        complete++;
    }
}

static struct {
    int challenge;
    char serverCommands[MAX_RELIABLE_COMMANDS][MAX_STRING_CHARS];
} clc;
typedef struct { int challenge; netchan_t netchan; } client_t;
#include "legacy.inc"

static void packets(void) {
    cvar_t zero={0},port={0};
    showpackets=showdrop=&zero;
    net_qport=&port;
    port.integer=54321;
    byte data[MAX_MSGLEN];
    for(int k=0;k<64;k++) {
        int n=(int[]){0,1,1299,1300,1301,2600,16384,3900}[(k/2)%8];
        for(int i=0;i<n;i++) data[i]=next()>>24;
        for(int legacy=0;legacy<=1;legacy++) {
            netchan_t sender;
            Netchan_Setup(k%2?NS_CLIENT:NS_SERVER,&sender,(netadr_t){0},54321,34567,legacy);
            Netchan_Setup(k%2?NS_SERVER:NS_CLIENT,&receiver,(netadr_t){0},54321,34567,legacy);
            sender.outgoingSequence=k+1;
            if(legacy && n>=32) {
                msg_t m;
                const char *cmd="print 50% done";
                MSG_Init(&m,data,sizeof(data));
                if(k%2) {
                    MSG_WriteLong(&m,1234);
                    MSG_WriteLong(&m,789);
                    MSG_WriteLong(&m,3);
                    m.cursize=n;
                    clc.challenge=34567;
                    strcpy(clc.serverCommands[3],cmd);
                    CL_Netchan_Encode(&m);
                } else {
                    client_t cl={34567,sender};
                    MSG_WriteLong(&m,3);
                    m.cursize=n;
                    SV_Netchan_Encode(&cl,&m,cmd);
                }
            }
            printf("%s\t%d\t",legacy?"legacy":"packet",k);
            complete=0;
            Netchan_Transmit(&sender,n,data);
            while(sender.unsentFragments) Netchan_TransmitNextFragment(&sender);
            if(complete!=1) abort();
            putchar('\n');
        }
    }
    for(int k=0;k<256;k++) {
        msg_t m;
        MSG_Init(&m,data,sizeof(data));
        m.cursize=1536+k;
        for(int i=0;i<m.cursize;i++) data[i]=i<256?i:(next()>>24)%(1+k%24);
        printf("adaptive\t%d\t",k);
        Huff_Compress(&m,0);
        hex(data,m.cursize);
        putchar(' ');
        Huff_Decompress(&m,0);
        if(m.cursize!=1536+k) abort();
        hex(data,m.cursize);
        putchar('\n');
    }
}
int main(int argc,char **argv) {
    MSG_initHuffman();
    if(argc==2 && !strcmp(argv[1],"tables")) { tables(); return 0; }
    messages();
    packets();
}
