#version 450
layout(push_constant) uniform Light { mat4 clip; };
layout(location=0) in vec3 position;
layout(location=4) in vec3 origin;
layout(location=5) in vec3 x;
layout(location=6) in vec3 y;
layout(location=7) in vec3 z;
void main() {
    gl_Position=clip*vec4(origin+mat3(x,y,z)*position,1.);
}
