// SPDX-License-Identifier: GPL-2.0-or-later
#include "server.h"

serverStatic_t svs;
leakyBucket_t outboundLeakyBucket;
cvar_t *cl_shownet;
#define CV(name, num, val) cvar_t *name=&(cvar_t){.integer=num,.string=val}
CV(sv_maxclients,4,"4");
CV(sv_privateClients,1,"1");
CV(sv_hostname,0,"Test");
CV(sv_mapname,0,"arena");
CV(sv_minPing,0,"0");
CV(sv_maxPing,99,"99");
CV(sv_gametype,0,"0");
CV(sv_pure,1,"1");
CV(com_protocol,71,"71");
CV(com_legacyprotocol,0,"0");
CV(com_gamename,0,"baseq3");

void Com_Error(int code,const char *fmt,...) { abort(); }
void Com_Printf(const char *fmt,...) {}
void Com_DPrintf(const char *fmt,...) {}
const char *NET_AdrToString(netadr_t a) { return ""; }
qboolean SVC_RateLimit(leakyBucket_t *b,int burst,int period) { return qfalse; }
qboolean SVC_RateLimitAddress(netadr_t a,int burst,int period) { return qfalse; }
float Cvar_VariableValue(const char *s) { return 0; }
int Cvar_VariableIntegerValue(const char *s) { return 0; }
char *Cvar_VariableString(const char *s) { return ""; }
char *Cvar_InfoString(int mask) { return "\\sv_hostname\\Test"; }
static char challenge[32];
char *Cmd_Argv(int i) { return challenge; }
static playerState_t ps;
playerState_t *SV_GameClientNum(int i) { return &ps; }
static int index_case;
static void record(const char *name,const byte *data,int n) {
    printf("%s\t%d\t",name,index_case);
    for(int i=0;i<n;i++) printf("%02x",data[i]);
    putchar('\n');
}
void NET_OutOfBandPrint(netsrc_t sock,netadr_t adr,const char *format,...) {
    byte data[MAX_MSGLEN]={255,255,255,255};
    va_list ap;
    va_start(ap,format);
    int n=vsnprintf((char *)data+4,sizeof(data)-4,format,ap);
    va_end(ap);
    record("query",data,n+4);
}
#include "queries.inc"
int main(void) {
    static client_t clients[4];
    svs.clients=clients;
    clients[1].state=CS_ACTIVE;
    strcpy(clients[1].name,"unit");
    for(index_case=0;index_case<64;index_case++) {
        sprintf(challenge,"%d",index_case*99);
        clients[1].ping=index_case;
        ps.persistant[0]=index_case-10;
        SVC_Info((netadr_t){0});
        SVC_Status((netadr_t){0});
    }
}
