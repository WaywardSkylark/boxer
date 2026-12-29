#version 450
layout(push_constant) uniform Camera { mat4 mvp; uint options; } camera;
layout(location=0) in vec3 position;
layout(location=1) in vec2 texture_uv;
layout(location=3) in vec4 normal_material;
layout(location=4) in vec3 origin;
layout(location=5) in vec3 x;
layout(location=6) in vec3 y;
layout(location=7) in vec3 z;
layout(location=8) in vec3 tint;
layout(location=9) in vec3 eye;
layout(location=10) in vec3 options;
layout(location=0) out vec2 uv;
layout(location=1) flat out vec4 paint;
layout(location=2) flat out int material;
layout(location=3) out vec3 world;
layout(location=4) out vec3 normal;
layout(location=5) flat out float beam;
layout(location=6) out vec3 sight;
layout(location=7) flat out float masked;
void main() {
    world=origin+mat3(x,y,z)*position;
    gl_Position=camera.mvp*vec4(world,1.);
    normal=normalize(mat3(cross(y,z),cross(z,x),cross(x,y))*normal_material.xyz);
    sight=eye-world;
    material=int(normal_material.w);
    // Keep front paint from showing through the resin in a rear view.
    // Each eye tests the animated part's forward axis. Shadows stay whole.
    if (material==7) {
        if (dot(x,eye-origin)<0.) gl_Position=vec4(0.,0.,-1.,1.);
        material=5;
    }
    uv=texture_uv;
    paint=vec4(tint,options.y);
    beam=1.-options.x;
    masked=options.z;
}
