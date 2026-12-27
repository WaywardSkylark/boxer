#version 450
layout(push_constant) uniform Camera { mat4 mvp; uint options; } camera;
layout(location=0) in vec3 position;
layout(location=1) in vec2 texture_uv;
layout(location=2) in vec4 vertex_color;
layout(location=0) out vec2 uv;
layout(location=1) out vec4 color;
layout(location=2) flat out uint test;
#ifdef SUN
layout(location=3) out vec3 sunPosition;
layout(location=4) out vec3 sunNormal;
layout(location=5) flat out float beam;
#endif
void main() {
    gl_Position = camera.mvp * vec4(position,1);
    uv = texture_uv;
#ifdef SUN
    beam=1.;
    sunPosition=position; sunNormal=vec3(0);
#endif
    color = vertex_color;
    test = camera.options & 7u;
}
