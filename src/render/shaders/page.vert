#version 450
layout(push_constant) uniform Camera { mat4 mvp; uint options; } camera;
layout(location=0) in vec3 position;
layout(location=1) in vec2 firstUV;
layout(location=2) in vec4 firstTint;
layout(location=3) in vec2 secondUV;
layout(location=4) in vec4 secondTint;
layout(location=0) out vec4 coords;
layout(location=1) out vec3 a;
layout(location=2) out vec3 b;
layout(location=3) out vec3 world;
layout(location=4) out vec3 normal;
layout(location=5) flat out float beam;
layout(location=6) flat out uint finish;
void main() {
    gl_Position = camera.mvp * vec4(position,1);
    coords = vec4(firstUV,secondUV);
    a = firstTint.rgb;
    b = secondTint.rgb;
    world = position;
    normal = vec3(0);
    beam = 1.;
    finish = camera.options >> 8;
}
