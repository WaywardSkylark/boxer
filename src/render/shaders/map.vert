#version 450
layout(push_constant) uniform Camera { mat4 mvp; uint options; } camera;
layout(location=0) in vec3 position;
layout(location=1) in vec2 texture_uv;
layout(location=2) in vec4 vertex_color;
layout(location=0) out vec2 uv;
layout(location=1) out vec4 color;
layout(location=2) flat out uint test;
#ifdef SHINE
layout(location=6) flat out uint finish;
#endif
#ifdef SUN
layout(location=3) out vec3 sunPosition;
layout(location=4) out vec3 sunNormal;
layout(location=5) flat out float beam;
#endif
#ifdef PAGE
layout(location=3) in vec2 pageUV;
layout(location=4) in vec4 pageColor;
layout(location=7) out vec2 lightUV;
layout(location=8) out vec3 lightColor;
#ifdef CURVED
layout(location=5) in vec3 surfaceNormal;
#endif
#elif defined(CURVED)
layout(location=3) in vec3 surfaceNormal;
#endif
void main() {
    // Whole steps from the centre of the world, see cell_instance. 0 for everything but cells.
    vec3 at = position + vec3(bitfieldExtract(gl_InstanceIndex,0,16),gl_InstanceIndex>>16,0)*256.;
    gl_Position = camera.mvp * vec4(at,1);
    uv = texture_uv;
#ifdef PAGE
    lightUV=pageUV;
    lightColor=pageColor.rgb;
#endif
#ifdef SUN
    beam=1.;
    sunPosition=at; sunNormal=vec3(0);
#endif
#ifdef CURVED
    sunNormal=surfaceNormal;
#endif
    color = vertex_color;
    test = camera.options & 7u;
#ifdef SHINE
    finish = camera.options >> 8;
#if defined(FINISH) && !defined(CURVED)
    // Decode two 12-bit octahedral coordinates before interpolation.
    if ((finish&1024u)!=0u) {
        uvec3 b=uvec3(vertex_color.rgb*255.+.5);
        vec2 xy=vec2(b.x|((b.z&15u)<<8),b.y|((b.z>>4)<<8))*(2./4095.)-1.;
        vec3 n=vec3(xy,1.-abs(xy.x)-abs(xy.y));
        n.xy+=mix(vec2(1.),vec2(-1.),greaterThanEqual(xy,vec2(0.)))*max(-n.z,0.);
        sunNormal=normalize(n);
    }
#endif
#endif
}
