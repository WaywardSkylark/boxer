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
    }
}
