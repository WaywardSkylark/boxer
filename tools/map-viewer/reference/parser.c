// SPDX-License-Identifier: GPL-2.0-or-later
// Host the unmodified renderer parser. Input is a stream of scripts in
// FS_ListFiles order, NUL separated. Picture lookup records requests only.
#include "tr_shader.c"

refimport_t ri;
trGlobals_t tr;
static cvar_t grey;
cvar_t *r_greyscale = &grey;
static char *names[MAX_SHADER_FILES], *files[MAX_SHADER_FILES];
static int count;
static image_t pictures[128], white, light, *lm = &light, video;
static unsigned used;
static char **list(const char *dir, const char *ext, int *n) { *n=count; return names; }
static long read_script(const char *path, void **data) {
    *data=files[atoi(path+8)];
    return strlen(*data);
}
static void release(char **unused) {}
static void *alloc_bytes(int n, ha_pref pref) { return calloc(1,n); }
static void quiet(int level, const char *fmt, ...) {}
void Com_Printf(const char *fmt, ...) {}
void Com_Error(int level, const char *fmt, ...) { fprintf(stderr,"%s\n",fmt); exit(2); }
void R_InitSkyTexCoords(float h) {}
image_t *R_FindImageFile(const char *name, imgType_t type, imgFlags_t flags) {
    if(used>=128) exit(3);
    image_t *p=&pictures[used++];
    Q_strncpyz(p->imgName,name,sizeof p->imgName);
    p->flags=flags;
    return p;
}
static int cinema(const char *name,int x,int y,int w,int h,int bits) {
    Q_strncpyz(video.imgName,name,sizeof video.imgName);
    return 0;
}
static void number(float f) {
    unsigned n; memcpy(&n,&f,4); printf(" %08x",n);
}
static void vector(const float *p,int n) { for(int i=0;i<n;i++) number(p[i]); }
static void wave_record(waveForm_t w) {
    printf(" %d",w.func); number(w.base); number(w.amplitude); number(w.phase); number(w.frequency);
}
static void record(int i,char *name,char *body) {
    used=0;
    memset(texMods,0,sizeof texMods);
    InitShader(name,0);
    int winner=FindShaderInShaderText(name)==body;
    int ok=ParseShader(&body);
    printf("shader\t%d\t%s %d %d",i,name,winner,ok);
    if(!ok) { puts(""); return; }
    printf(" %u %u %d %d %d %d %d %d",shader.surfaceFlags,shader.contentFlags,shader.cullType,
        shader.noMipMaps,shader.noPicMip,shader.polygonOffset,shader.entityMergable,shader.isSky);
    number(shader.sort); number(shader.clampTime); number(shader.portalRange);
    vector(shader.fogParms.color,3); number(shader.fogParms.depthForOpaque); number(shader.sky.cloudHeight);
    printf(" %s %s\n",shader.sky.outerbox[0]?shader.sky.outerbox[0]->imgName:"-",
        shader.sky.innerbox[0]?shader.sky.innerbox[0]->imgName:"-");
    for(int j=0;j<shader.numDeforms;j++) {
        deformStage_t *d=&shader.deforms[j];
        printf("deform\t%d\t%d %d",i,j,d->deformation);
        vector(d->moveVector,3); wave_record(d->deformationWave); number(d->deformationSpread);
        number(d->bulgeWidth); number(d->bulgeHeight); number(d->bulgeSpeed); puts("");
    }
    for(int j=0;j<MAX_SHADER_STAGES && stages[j].active;j++) {
        shaderStage_t *s=&stages[j];
        textureBundle_t *b=s->bundle;
        printf("stage\t%d\t%d %u %d %d %d %d %d %d %d",i,j,s->stateBits,s->rgbGen,s->alphaGen,
            b->tcGen,s->isDetail,b->isLightmap,b->isVideoMap,b->numImageAnimations);
        number(b->imageAnimationSpeed);
        for(int k=0;k<4;k++) printf(" %u",s->constantColor[k]);
        wave_record(s->rgbWave); wave_record(s->alphaWave);
        for(int k=0;k<2;k++) vector(b->tcGenVectors[k],3);
        for(int k=0;k<MAX_IMAGE_ANIMATIONS && b->image[k];k++)
            printf(" %s %d",b->image[k]->imgName,b->image[k]->flags);
        puts("");
        for(int k=0;k<b->numTexMods;k++) {
            texModInfo_t *m=&b->texMods[k];
            printf("mod\t%d\t%d %d %d",i,j,k,m->type);
            wave_record(m->wave); vector(m->matrix[0],2); vector(m->matrix[1],2);
            vector(m->translate,2); vector(m->scale,2); vector(m->scroll,2); number(m->rotateSpeed); puts("");
        }
    }
}
int main(void) {
    ri.Printf=quiet; ri.Error=Com_Error; ri.Hunk_Alloc=alloc_bytes;
    ri.FS_ListFiles=list; ri.FS_FreeFileList=release; ri.FS_ReadFile=read_script; ri.FS_FreeFile=free;
    ri.CIN_PlayCinematic=cinema; tr.scratchImage[0]=&video;
    tr.whiteImage=&white; tr.lightmaps=&lm;
    strcpy(white.imgName,"$whiteimage"); strcpy(light.imgName,"$lightmap");
    while(count<MAX_SHADER_FILES) {
        size_t cap=0;
        if(getdelim(&files[count],&cap,0,stdin)<0) break;
        names[count]=malloc(20); sprintf(names[count],"%d",count); count++;
    }
    ScanAndLoadShaderFiles();
    char *p=s_shaderText;
    for(int i=0;;i++) {
        char *t=COM_ParseExt(&p,qtrue);
        if(!*t) break;
        char name[MAX_TOKEN_CHARS]; Q_strncpyz(name,t,sizeof name);
        record(i,name,p);
        if(!SkipBracedSection(&p,0)) return 1;
    }
    return !count;
}
