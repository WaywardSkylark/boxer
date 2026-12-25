// SPDX-License-Identifier: GPL-2.0-or-later
// Pass through the renderer calls from a single timedemo. Only serialize
// pointer-free data. Registrations precede the first frame that uses them.
#define GL_GLEXT_PROTOTYPES
#include <GL/gl.h>
#include "tr_local.h"
#include <dlfcn.h>
#include <time.h>

enum { W=960, H=600 };
_Static_assert(sizeof(refEntity_t)==140 && sizeof(refdef_t)==368 && sizeof(polyVert_t)==24,"ref ABI");
static refexport_t api, gl;
static refimport_t host;
static FILE *file;
static byte pixels[W*H*4], encoded[W*H*4], calls[8<<20];
static size_t used;
static int active, number, ms, late;
static long long cpu, wall;

static long long ns(clockid_t id) {
    struct timespec ts;
    if(clock_gettime(id,&ts)) abort();
    return ts.tv_sec*1000000000LL+ts.tv_nsec;
}
#define FORWARD(call) do { \
    long long t_start=ns(CLOCK_MONOTONIC), c_start=ns(CLOCK_THREAD_CPUTIME_ID); \
    gl.call; \
    cpu+=ns(CLOCK_THREAD_CPUTIME_ID)-c_start; wall+=ns(CLOCK_MONOTONIC)-t_start; \
} while(0)

static void emit(const void *p,size_t n) {
    if(fwrite(p,1,n,file)!=n) abort();
}
static void name(const char *s) {
    size_t n=strlen(s);
    if(n>255) abort();
    fputc(n,file);
    emit(s,n);
}
static void push(const void *p,size_t n) {
    if(n>sizeof(calls)-used) abort();
    memcpy(calls+used,p,n);
    used+=n;
}
static void op(byte code) { push(&code,1); }

static void asset(int tag,int id,const char *s) {
    if(!id) return;
    fputc(tag,file);
    emit(&id,sizeof id);
    name(s);
    late=1;
}
#define REGISTER(fn,tag) static int fn(const char *s) { \
    int id=gl.fn(s); asset(tag,id,s); return id; }
REGISTER(RegisterModel,'M')
REGISTER(RegisterSkin,'K')
REGISTER(RegisterShader,'S')
REGISTER(RegisterShaderNoMip,'N')
static void font(const char *s,int size,fontInfo_t *info) {
    gl.RegisterFont(s,size,info);
    for(int i=0;i<256;i++) if(info->glyphs[i].shaderName[0])
        asset('N',info->glyphs[i].glyph,info->glyphs[i].shaderName);
}
static void world(const char *s) { gl.LoadWorld(s); fputc('W',file); name(s); }
static void remap(const char *a,const char *b,const char *c) {
    gl.RemapShader(a,b,c);
    fputc('R',file); name(a); name(b); name(c?c:"");
}
static void clear(void) { FORWARD(ClearScene()); op('c'); }
static void entity(const refEntity_t *e) {
    FORWARD(AddRefEntityToScene(e)); op('e'); push(e,sizeof *e);
}
static void poly(int id,int count,const polyVert_t *v,int n) {
    FORWARD(AddPolyToScene(id,count,v,n));
    int args[]={id,count,n};
    op('p'); push(args,sizeof args); push(v,sizeof *v*count*n);
}
static void light(const vec3_t pos,float power,float r,float g,float b) {
    FORWARD(AddLightToScene(pos,power,r,g,b));
    float args[]={pos[0],pos[1],pos[2],power,r,g,b};
    op('l'); push(args,sizeof args);
}
static void additive(const vec3_t pos,float power,float r,float g,float b) {
    FORWARD(AddAdditiveLightToScene(pos,power,r,g,b));
    float args[]={pos[0],pos[1],pos[2],power,r,g,b};
    op('a'); push(args,sizeof args);
}
static void scene(const refdef_t *rd) {
    FORWARD(RenderScene(rd));
    if(!(rd->rdflags&RDF_NOWORLDMODEL)) { active=1; ms=rd->time; }
    op('v'); push(rd,sizeof *rd);
}
static void color(const float *c) {
    FORWARD(SetColor(c));
    const vec4_t white={1,1,1,1};
    op('t'); push(c?c:white,sizeof white);
}
static void pic(float x,float y,float w,float h,float s,float t,float u,float v,int id) {
    FORWARD(DrawStretchPic(x,y,w,h,s,t,u,v,id));
    float args[]={x,y,w,h,s,t,u,v};
    op('d'); push(args,sizeof args); push(&id,sizeof id);
}
static void capture(const byte *data,int n) {
    char path[1024];
    snprintf(path,sizeof path,"%s-%03d.bgr",getenv("PREFIX"),number);
    FILE *out=fopen(path,"wb");
    if(!out || n!=W*H*3 || fwrite(data,1,n,out)!=(size_t)n || fclose(out)) abort();
}
static void begin(stereoFrame_t stereo) {
    cpu=wall=active=used=0;
    FORWARD(BeginFrame(stereo));
}
static void end(int *front,int *back) {
    if(!active) { gl.EndFrame(front,back); return; }
    number++;
    int shot=number%10==5;
    int measure=!shot && number>5 && !late;
    unsigned query=0;
    if(shot) {
        // RB_TakeVideoFrameCmd reads immediately. Flush the last HUD batch
        // as RB_SwapBuffers would, by switching to a clipped default quad.
        gl.DrawStretchPic(-2,-2,1,1,0,0,1,1,0);
        gl.TakeVideoFrame(W,H,pixels,encoded,qfalse);
    }
    if(measure) {
        glGenQueries(1,&query);
        glBeginQuery(GL_TIME_ELAPSED,query);
    }
    FORWARD(EndFrame(front,back));
    if(measure) glEndQuery(GL_TIME_ELAPSED);
    {
        long long t=ns(CLOCK_MONOTONIC), c=ns(CLOCK_THREAD_CPUTIME_ID);
        glFinish();
        cpu+=ns(CLOCK_THREAD_CPUTIME_ID)-c; wall+=ns(CLOCK_MONOTONIC)-t;
    }
    if(measure) {
        GLuint64 gpu=0;
        glGetQueryObjectui64v(query,GL_QUERY_RESULT,&gpu);
        glDeleteQueries(1,&query);
        if(!gpu || glGetError()!=GL_NO_ERROR) abort();
        fprintf(stderr,"\ncost\t%d\t%.6f\t%.6f\t%.6f\n",number,cpu/1e6,gpu/1e6,wall/1e6);
    }
    int header[]={number,ms,shot,measure};
    fputc('B',file); emit(header,sizeof header); emit(calls,used); fputc('E',file);
    late=active=0;
}

refexport_t *GetRefAPI(int version,refimport_t *imports) {
    if(version!=REF_API_VERSION) return NULL;
    void *lib=dlopen(getenv("VIEW_RENDERER"),RTLD_NOW|RTLD_LOCAL);
    if(!lib) return NULL;
    refexport_t *(*init)(int,refimport_t *)=dlsym(lib,"GetRefAPI");
    if(!init) return NULL;
    host=*imports;
    host.CL_WriteAVIVideoFrame=capture;
    refexport_t *real=init(version,&host);
    if(!real) return NULL;
    file=fopen(getenv("STREAM"),"wb");
    if(!file) abort();
    api=gl=*real;
    api.RegisterModel=RegisterModel; api.RegisterSkin=RegisterSkin;
    api.RegisterShader=RegisterShader; api.RegisterShaderNoMip=RegisterShaderNoMip;
    api.RegisterFont=font; api.LoadWorld=world; api.RemapShader=remap;
    api.ClearScene=clear; api.AddRefEntityToScene=entity; api.AddPolyToScene=poly;
    api.AddLightToScene=light; api.AddAdditiveLightToScene=additive;
    api.RenderScene=scene; api.SetColor=color; api.DrawStretchPic=pic;
    api.BeginFrame=begin; api.EndFrame=end;
    return &api;
}
