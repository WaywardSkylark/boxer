// SPDX-License-Identifier: GPL-2.0-or-later
// A test renderer module. The reference engine loads this through cl_renderer.
// Forward the renderer API to opengl1, replacing only the world camera, time,
// and scene submissions. Read before the HUD via the renderer's AVI command.
#include "tr_local.h"
#include <dlfcn.h>

#ifdef VIEW_HD
enum { W=1920, H=1080 };
#else
enum { W=960, H=600 };
#endif
static refexport_t api, gl;
static refimport_t host;
static byte readback[W*H*4], encoded[W*H*4];
static qhandle_t inline_models[1024];
static refEntity_t entities[MAX_REFENTITIES];
static int nmodels, nentities, requested;

static void frame(const byte *data, int n) {
    if(n!=W*H*3) exit(4);
    FILE *out=fopen(getenv("VIEW_BGR"),"wb");
    if(!out || fwrite(data,1,n,out)!=(size_t)n || fclose(out)) exit(5);
    host.Cmd_ExecuteText(EXEC_INSERT,"quit\n");
}

static qhandle_t model(const char *name) {
    qhandle_t id=gl.RegisterModel(name);
    if(name[0]=='*' && id && nmodels<1024) inline_models[nmodels++]=id;
    return id;
}

static void clear(void) { nentities=0; gl.ClearScene(); }
static void entity(const refEntity_t *e) {
    gl.AddRefEntityToScene(e);
    if(e->reType!=RT_MODEL || nentities>=MAX_REFENTITIES) return;
    for(int i=0;i<nmodels;i++) if(e->hModel==inline_models[i]) {
        entities[nentities++]=*e;
        return;
    }
}

#include "jobs.h"

static void scene(const refdef_t *input) {
    if(requested || (input->rdflags&RDF_NOWORLDMODEL)) { gl.RenderScene(input); return; }
    refdef_t v={0};
    float pitch,yaw;
    if(sscanf(getenv("VIEW_CAMERA"),"%f %f %f %f %f",&v.vieworg[0],&v.vieworg[1],
            &v.vieworg[2],&pitch,&yaw)!=5) exit(3);
    pitch*=M_PI/180; yaw*=M_PI/180;
    float cp=cosf(pitch), sp=sinf(pitch), cy=cosf(yaw), sy=sinf(yaw);
    VectorSet(v.viewaxis[0],cp*cy,cp*sy,-sp);
    VectorSet(v.viewaxis[1],-sy,cy,0);
    VectorSet(v.viewaxis[2],sp*cy,sp*sy,cp);
    v.width=W; v.height=H;
    v.fov_x=90; v.fov_y=atan2(H,W)*360/M_PI;
    v.time=atoi(getenv("VIEW_MS"));
    gl.ClearScene();
    const char *job=getenv("VIEW_JOB");
    if(job && *job) fixed_scene(job,&v);
    else for(int i=0;i<nentities;i++) gl.AddRefEntityToScene(&entities[i]);
    // Allow a complete fade-in between two successive GL1 frames.
    static int warmed;
    if(job && !strcmp(job,"flare") && !warmed) {
        warmed=1;
        v.time-=200;
        gl.RenderScene(&v);
        return;
    }
    gl.RenderScene(&v);
    gl.TakeVideoFrame(W,H,readback,encoded,qfalse);
    requested=1;
}

refexport_t *GetRefAPI(int version,refimport_t *imports) {
    if(version!=REF_API_VERSION) return NULL;
    void *lib=dlopen(getenv("VIEW_RENDERER"),RTLD_NOW|RTLD_LOCAL);
    if(!lib) { fprintf(stderr,"%s\n",dlerror()); return NULL; }
    refexport_t *(*open_renderer)(int,refimport_t *)=dlsym(lib,"GetRefAPI");
    if(!open_renderer) return NULL;
    host=*imports;
    host.CL_WriteAVIVideoFrame=frame;
    refexport_t *real=open_renderer(version,&host);
    if(!real) return NULL;
    api=gl=*real;
    api.RegisterModel=model;
    api.AddRefEntityToScene=entity;
    api.ClearScene=clear;
    api.RenderScene=scene;
    return &api;
}
