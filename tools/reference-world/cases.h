// SPDX-License-Identifier: GPL-2.0-or-later
// Additional collision records. The entity record only travels in the
// comparison pipe, never in a test fixture.
static void points(const char *map, unsigned seed, unsigned count) {
    int sum;
    CM_LoadMap(map, qfalse, &sum);
    const unsigned char *s = (const unsigned char *)CM_EntityString();
    printf("map\t0\t%08x %d %d %d\n", (unsigned)sum, cm.numSubModels, cm.numClusters, cm.numAreas);
    printf("entities\t0\t");
    while (*s) printf("%02x", *s++);
    putchar('\n');
    for (unsigned i=0; i<count; ++i) {
        int model = (i&1) ? (i/2)%cm.numSubModels : 0;
        vec3_t low, high, p;
        CM_ModelBounds(model,low,high);
        for (int k=0; k<3; ++k) p[k] = coordinate(&seed, low[k], high[k]);
        int l=CM_PointLeafnum(p);
        printf("point\t%u\t%d %d %d %08x\n", i,l,CM_LeafCluster(l),CM_LeafArea(l),
               (unsigned)CM_PointContents(p,model));
        int leaves[8],last;
        for (int k=0;k<3;k++) { low[k]=p[k]-24; high[k]=p[k]+24; }
        int n=CM_BoxLeafnums(low,high,leaves,8,&last);
        printf("leaves\t%u\t%d",i,last);
        for (int j=0;j<n;j++) printf(" %d",leaves[j]);
        putchar('\n');
    }
}

// Fixed-width fields make the full stream cheap to emit and easy to diff.
static void result(const char *name, unsigned i, const trace_t *t) {
    unsigned fields[] = {
        t->allsolid,t->startsolid,bits(t->fraction),
        bits(t->endpos[0]),bits(t->endpos[1]),bits(t->endpos[2]),
        bits(t->plane.normal[0]),bits(t->plane.normal[1]),bits(t->plane.normal[2]),
        bits(t->plane.dist),t->plane.type,t->plane.signbits,t->surfaceFlags,t->contents,t->entityNum
    };
    char line[200];
    int n = snprintf(line,sizeof line,"%s\t%u\t",name,i);
    for (int j=0;j<ARRAY_LEN(fields);j++) {
        for (int k=28;k>=0;k-=4) line[n++]="0123456789abcdef"[(fields[j]>>k)&15];
        line[n++]=j+1==ARRAY_LEN(fields)?'\n':' ';
    }
    fwrite(line,1,n,stdout);
}

static void geometry(void) {
    for (int i=0;i<cm.numSurfaces;i++) {
        if (!cm.surfaces[i]) continue;
        patchCollide_t *pc=cm.surfaces[i]->pc;
        printf("patch\t%d\t%d %d",i,pc->numPlanes,pc->numFacets);
        vector(pc->bounds[0]); vector(pc->bounds[1]); putchar('\n');
        for (int j=0;j<pc->numPlanes;j++) {
            float *p=pc->planes[j].plane;
            printf("plane\t%d\t%08x %08x %08x %08x\n",j,bits(p[0]),bits(p[1]),bits(p[2]),bits(p[3]));
        }
        for (int j=0;j<pc->numFacets;j++) {
            facet_t *f=&pc->facets[j];
            printf("facet\t%d\t%d",j,f->surfacePlane);
            for (int k=0;k<f->numBorders;k++) printf(" %d",2*f->borderPlanes[k]+f->borderInward[k]);
            putchar('\n');
        }
    }
    for (int i=-1;i<=cm.numClusters;i++) {
        byte *row=CM_ClusterPVS(i);
        printf("pvs\t%d\t",i);
        for (int k=0;k<cm.clusterBytes;k++) printf("%02x",row[k]);
        putchar('\n');
    }
}

static void suite(const char *map, unsigned seed, unsigned count, const char *mode) {
    int sum;
    CM_LoadMap(map,qfalse,&sum);
    if (!strcmp(mode,"geometry")) { geometry(); return; }
    vec3_t low,high,mins={-15,-15,-24},maxs={15,15,32};
    vec3_t origin={31,-18,7},angles={15,30,45};
    vec3_t lo={-19,-19,-30},hi={19,19,40};
    CM_ModelBounds(0,low,high);
    if (!strcmp(mode,"handle")) {
        CM_ModelBounds(CM_TempBoxModel(lo,hi,1),low,high);
        return;
    }
    cPatch_t **patches=Z_Malloc(cm.numSurfaces*sizeof *patches);
    int n=0, models=cm.numSubModels;
    for (int j=0;j<cm.numSurfaces;j++) if(cm.surfaces[j]) patches[n++]=cm.surfaces[j];
    const char *moving[]={"ray","box","capsule"}, *still[]={"fixed","fixedBox","fixedCapsule"};
    // The public lookup rejects 254. Give the internal narrow phase a model
    // at that index, only during the capsule-target cases.
    cmodel_t shadow[255]={0}, *actual=cm.cmodels;
    VectorCopy(lo,shadow[254].mins);
    VectorCopy(hi,shadow[254].maxs);
    for (unsigned i=0;i<count;i++) {
        vec3_t a,b;
        cPatch_t *p=n && (i&1) ? patches[(i/2)%n] : NULL;
        for (int j=0;j<3;j++) {
            float l=p?p->pc->bounds[0][j]-48:low[j],h=p?p->pc->bounds[1][j]+48:high[j];
            a[j]=coordinate(&seed,l,h);
            b[j]=coordinate(&seed,l,h);
        }
        trace_t t;
        for (int k=0;k<3;k++) {
            float *l=k?mins:NULL,*h=k?maxs:NULL;
            CM_BoxTrace(&t,a,b,l,h,0,0x10001,k==2); result(moving[k],i,&t);
            CM_BoxTrace(&t,a,a,l,h,0,0x10001,k==2); result(still[k],i,&t);
        }
        int m=models>1 ? 1+i%(models-1) : 0;
        vec3_t ml,mh;
        CM_ModelBounds(m,ml,mh);
        for (int j=0;j<3;j++) {
            a[j]=coordinate(&seed,ml[j]-48,mh[j]+48);
            b[j]=coordinate(&seed,ml[j]-48,mh[j]+48);
        }
        CM_BoxTrace(&t,a,b,mins,maxs,m,-1,i&1); result("inline",i,&t);
        CM_TransformedBoxTrace(&t,a,b,mins,maxs,m,-1,origin,angles,i&1); result("turned",i,&t);
        printf("local\t%u\t%08x\n",i,(unsigned)CM_TransformedPointContents(a,m,origin,angles));
        for(int j=0;j<3;j++) {
            a[j]=coordinate(&seed,-80,80);
            b[j]=coordinate(&seed,-80,80);
        }
        for (int k=0;k<2;k++) {
            if(k) { cm.cmodels=shadow; cm.numSubModels=255; }
            for(int u=0;u<2;u++) {
                m=CM_TempBoxModel(lo,hi,k);
                CM_BoxTrace(&t,a,b,mins,maxs,m,-1,u);
                result(k?(u?"capCap":"boxCap"):(u?"capBox":"boxBox"),i,&t);
                m=CM_TempBoxModel(lo,hi,k);
                CM_BoxTrace(&t,a,a,mins,maxs,m,-1,u);
                result(k?(u?"cc":"bc"):(u?"cb":"bb"),i,&t);
            }
            cm.cmodels=actual; cm.numSubModels=models;
        }
        if(cm.numAreas) {
            int x=(i/4)%cm.numAreas, y=(x+1)%cm.numAreas;
            CM_AdjustAreaPortalState(x,y,i%4<2);
            byte row[32]={0};
            int bytes=CM_WriteAreaBits(row,x);
            printf("area\t%u\t%d ",i,CM_AreasConnected(x,y));
            for(int j=0;j<bytes;j++) printf("%02x",row[j]);
            putchar('\n');
        }
    }
    Z_Free(patches);
}
