// SPDX-License-Identifier: GPL-2.0-or-later
#include "server.h"

serverStatic_t svs;
cvar_t *sv_maxclients=&(cvar_t){.integer=2}, *sv_mapname=&(cvar_t){.string="arena"},
       *com_sv_running=&(cvar_t){.integer=1};
static char out[8192], *arg;
static int n;
void Com_Printf(const char *fmt,...) {
    va_list ap;
    va_start(ap,fmt);
    n+=vsnprintf(out+n,sizeof out-n,fmt,ap);
    va_end(ap);
}
void Com_Error(int code,const char *fmt,...) { abort(); }
void Com_DPrintf(const char *fmt,...) {}
const char *NET_AdrToString(netadr_t a) { return "127.0.0.1"; }
int Cmd_Argc(void) { return 2; }
char *Cmd_Argv(int i) { return i ? arg : "clientkick"; }
static playerState_t ps;
playerState_t *SV_GameClientNum(int i) { return &ps; }
void SV_DropClient(client_t *cl,const char *reason) { abort(); }

#include "admin.inc"

static void record(int i) {
    printf("admin\t%d\t",i);
    for(int j=0;j<n;j++) printf("%02x",(unsigned char)out[j]);
    putchar('\n');
    n=0;
}

int main(void) {
    static client_t clients[2];
    svs.clients=clients;
    client_t *cl=&clients[1];
    strcpy(cl->name,"^2unit");
    strcpy(cl->userinfo,"\\name\\^2unit\\rate\\9000");
    cl->rate=9000;
    for(int i=0;i<32;i++) {
        cl->state=CS_ZOMBIE+i%4;
        cl->ping=i*513;
        SV_Status_f();
        record(i);
    }
    arg="unit"; SV_DumpUser_f(); record(32);
    arg="missing"; SV_DumpUser_f(); record(33);
    arg="2"; SV_KickNum_f(); record(34);
    arg="bad"; SV_KickNum_f(); record(35);
    arg="0"; SV_KickNum_f(); record(36);
}
