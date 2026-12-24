#version 450
layout(push_constant) uniform Camera { mat4 mvp; } camera;
layout(location=0) out vec2 uv;
layout(location=1) out float light;
const vec2 corners[6] = vec2[](vec2(0,0),vec2(0,1),vec2(1,1),
                               vec2(1,1),vec2(1,0),vec2(0,0));
const vec3 normal[6] = vec3[](vec3(0,0,1),vec3(1,0,0),vec3(0,0,-1),
                              vec3(-1,0,0),vec3(0,1,0),vec3(0,-1,0));
void main() {
    int face = gl_VertexIndex / 6;
    uv = corners[gl_VertexIndex % 6];
    vec2 q = vec2(2*uv.x-1,1-2*uv.y);
    vec3 pos = vec3(q,0);
    light = 1;
    if (face < 6) {
        vec3 n = normal[face];
        vec3 up = face < 4 ? vec3(0,1,0) : vec3(0,0,-n.y);
        pos = n + cross(up,n)*q.x + up*q.y;
        light = .52 + .48*max(dot(n,normalize(vec3(.5,1,.8))),0);
    }
    gl_Position = camera.mvp * vec4(pos,1);
}
