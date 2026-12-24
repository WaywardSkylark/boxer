// SPDX-License-Identifier: GPL-2.0-or-later
// Read only the validated, locally installed MD3 stream from compare.
// Include the real scalar interpolation routine, which is file-local.
#include "tr_model.c"
#include "tr_mesh.c"
#include "tr_surface.c"
#include "tr_marks.c"
cvar_t *r_marksOnTriangleMeshes;
static void marks(void);

void QDECL Com_Error(int level, const char *error, ...) { abort(); }
trGlobals_t tr;
refimport_t ri;
backEndState_t backEnd;
shaderCommands_t tess;
static trRefEntity_t ent;
static model_t mesh;
static cvar_t scale, bias;
cvar_t *r_lodscale=&scale, *r_lodbias=&bias;
static long truncate_float(float x) {return (long)x;}
int R_IQMLerpTag(orientation_t *tag,iqmData_t *data,int start,int end,float frac,const char *name) {
    abort();
}
static void vec(const float *v) {
    for(int i=0;i<3;i++) {
        unsigned bits;
        memcpy(&bits,v+i,4);
        printf(" %08x",bits);
    }
}
static void check(int id,md3Header_t *h) {
    tr.models[0]=tr.currentModel=&mesh;
    mesh.type=MOD_MESH;
    mesh.md3[0]=h;
    mesh.numLods=3;
    ent.e.frame=h->numFrames-1;
    ent.e.oldframe=0;
    md3Surface_t *s=(md3Surface_t *)((byte *)h+h->ofsSurfaces);
    md3Surface_t *p=s;
    for(int k=0;k<h->numSurfaces;k++,p=(md3Surface_t *)((byte *)p+p->ofsEnd)) {
        if(p->numVerts>=SHADER_MAX_VERTEXES || p->numTriangles*3>=SHADER_MAX_INDEXES) {
            printf("oversize\t%d\t1\n",id);return;
        }
    }
    for(int k=0;k<h->numSurfaces;k++,s=(md3Surface_t *)((byte *)s+s->ofsEnd)) {
        for(int j=0;j<3;j++) {
            LerpMeshVertexes_scalar(s,j==0?0:j==1?0.375f:1.0f);
            for(int i=0;i<s->numVerts;i+=1+s->numVerts/5) {
                printf("vertex\t%d\t%d %d %d",id,k,j,i);
                vec(tess.xyz[i]);vec(tess.normal[i]);puts("");
            }
        }
    }
    md3Tag_t *tags=(md3Tag_t *)((byte *)h+h->ofsTags);
    for(int i=0;i<h->numTags;i++) {
        orientation_t tag;
        int found=R_LerpTag(&tag,0,0,h->numFrames,0.375f,tags[i].name);
        printf("tag\t%d\t%d %d",id,i,found);
        vec(tag.origin);
        for(int j=0;j<3;j++) vec(tag.axis[j]);
        puts("");
    }
    for(int n=0;n<6;n++) {
        ent.e.origin[0]=n==0?-1:(1<<(2*n+3));
        bias.integer=n==4?1:n==5?-1:0;
        printf("lod\t%d\t%d %d\n",id,n,R_ComputeLOD(&ent));
    }
}
int main(void) {
    for(int i=0;i<FUNCTABLE_SIZE;i++)
        tr.sinTable[i]=sin(DEG2RAD(i*360.0f/(FUNCTABLE_SIZE-1)));
    backEnd.currentEntity=&ent;
    tr.viewParms.or.axis[0][0]=1;
    tr.viewParms.projectionMatrix[5]=1.6f;
    tr.viewParms.projectionMatrix[11]=-1;
    ri.ftol=truncate_float;
    scale.value=5;
    unsigned len;
    int id=0;
    while(fread(&len,sizeof len,1,stdin)==1) {
        if(len<sizeof(md3Header_t) || len>64*1024*1024) return 1;
        void *bytes=malloc(len);
        if(!bytes || fread(bytes,1,len,stdin)!=len) return 1;
        check(id++,bytes);
        free(bytes);
    }
    marks();
    return id==0 || ferror(stdin);
}

// One leaf, two references to a square split along its diagonal.
static void marks(void) {
    static world_t world;
    static shader_t shader;
    mnode_t leaf={0};
    msurface_t surface={0}, *list[]={&surface,&surface};
    int idx[]={0,2,1,0,3,2};
    int off=sizeof(srfSurfaceFace_t)+3*VERTEXSIZE*sizeof(float);
    srfSurfaceFace_t *f=calloc(1,off+sizeof idx);
    tr.world=&world;
    world.nodes=&leaf;
    leaf.nummarksurfaces=2;
    leaf.firstmarksurface=list;
    surface.shader=&shader;
    surface.data=(surfaceType_t *)f;
    f->surfaceType=SF_FACE;
    f->plane.normal[2]=1;f->plane.type=2;
    f->numPoints=4;f->numIndices=6;f->ofsIndices=off;
    memcpy((byte*)f+off,idx,sizeof idx);
    for(int i=0;i<4;i++) {
        f->points[i][0]=(i==1||i==2)?16:-16;
        f->points[i][1]=i>=2?16:-16;
    }
    for(int k=0;k<48;k++) {
        vec3_t p[4],proj={k%3,0,k==45?10:-10},out[64];
        markFragment_t frag[8];
        shader.surfaceFlags=k==46?SURF_NOMARKS:0;
        for(int i=0;i<4;i++) {
            p[i][0]=k-22+((i==1||i==2)?5:-5);
            p[i][1]=(i<2?6:-6);
            p[i][2]=3;
        }
        int n=R_MarkFragments(4,p,proj,k==47?2:64,out[0],k==22?1:8,frag);
        printf("mark\t%d\t%d",k,n);
        for(int j=0;j<n;j++) {
            printf(" %d %d",frag[j].firstPoint,frag[j].numPoints);
            for(int i=0;i<frag[j].numPoints;i++) vec(out[frag[j].firstPoint+i]);
        }
        puts("");
    }
    free(f);
}
