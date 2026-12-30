// Load for test-gpu-heap.sh: frames with so much geometry that the GPU's tiler heap has to grow while they are drawn.
// Every frame uses a new context, because a heap that has grown stays large; with "keep" one context draws them all.
// 4 DRAWS need 220 MB of heap, more than Mesa's limit of 128 MB. The picture is checked.
//   gpu-heap SECONDS [DRAWS [keep]]     prints "FRAMES WRONG", exit 0: no wrong frame
//   cc -O2 gpu-heap.c -o gpu-heap -lEGL -lGLESv2
#include <EGL/egl.h>
#include <EGL/eglext.h>
#include <GLES3/gl31.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>

enum { SIZE = 512, GRID = 512 }; // one quad per pixel: 1.5 million vertices
static const char *vs = "#version 310 es\n"
	"flat out highp vec4 a, b, c; flat out highp ivec2 q;\n"
	"void main() { int i = gl_VertexID / 6, k = gl_VertexID % 6; q = ivec2(i % 512, i / 512);\n"
	" ivec2 o = ivec2(k == 1 || k == 2 || k == 4 ? 1 : 0, k == 2 || k == 4 || k == 5 ? 1 : 0);\n"
	" if (k == 3) o = ivec2(0, 0); a = vec4(q, o); b = a * 2.0; c = a + b;\n"
	" gl_Position = vec4(vec2(q + o) / 256.0 - 1.0, 0.0, 1.0); }\n";
static const char *fs = "#version 310 es\nprecision highp float; precision highp int;\n"
	"flat in vec4 a, b, c; flat in ivec2 q; out vec4 color;\n"
	"void main() { bool ok = q == ivec2(gl_FragCoord.xy) && c.x == a.x * 3.0 && b.y == a.y * 2.0;\n"
	" color = vec4(ok ? 0.0 : 1.0, ok ? 1.0 : 0.0, float(q.x & 255) / 255.0, 1.0); }\n";

static GLuint shader(GLenum type, const char *text) {
	GLuint s = glCreateShader(type); GLint ok;
	glShaderSource(s, 1, &text, NULL); glCompileShader(s); glGetShaderiv(s, GL_COMPILE_STATUS, &ok);
	if (!ok) { char log[1024]; glGetShaderInfoLog(s, sizeof log, NULL, log); fprintf(stderr, "%s\n", log); exit(2); }
	return s;
}

int main(int argc, char **argv) {
	time_t end = time(NULL) + (argc > 1 ? atoi(argv[1]) : 10);
	int draws = argc > 2 ? atoi(argv[2]) : 1, keep = argc > 3;
	PFNEGLGETPLATFORMDISPLAYEXTPROC get = (PFNEGLGETPLATFORMDISPLAYEXTPROC)eglGetProcAddress("eglGetPlatformDisplayEXT");
	EGLDisplay d = get ? get(EGL_PLATFORM_SURFACELESS_MESA, EGL_DEFAULT_DISPLAY, NULL) : EGL_NO_DISPLAY;
	if (!eglInitialize(d, NULL, NULL) || !eglBindAPI(EGL_OPENGL_ES_API)) { fprintf(stderr, "no EGL\n"); return 2; }
	EGLint ca[] = { EGL_RENDERABLE_TYPE, EGL_OPENGL_ES3_BIT, EGL_SURFACE_TYPE, 0, EGL_NONE }, n = 0;
	EGLConfig cfg;
	if (!eglChooseConfig(d, ca, &cfg, 1, &n) || !n) { fprintf(stderr, "no EGL config\n"); return 2; }
	static unsigned char px[SIZE * SIZE * 4];
	int frames = 0, wrong = 0;
	EGLContext x = EGL_NO_CONTEXT;
	while (time(NULL) < end) {
		if (!frames || !keep) {
			EGLint xa[] = { EGL_CONTEXT_MAJOR_VERSION, 3, EGL_CONTEXT_MINOR_VERSION, 1, EGL_NONE };
			x = eglCreateContext(d, cfg, EGL_NO_CONTEXT, xa);
			if (!x || !eglMakeCurrent(d, EGL_NO_SURFACE, EGL_NO_SURFACE, x)) { fprintf(stderr, "no context\n"); return 2; }
			if (!frames && !strstr((const char *)glGetString(GL_RENDERER), "Mali")) { fprintf(stderr, "not the Mali GPU\n"); return 2; }
			GLuint p = glCreateProgram(), t, f, v; GLint ok;
			glAttachShader(p, shader(GL_VERTEX_SHADER, vs)); glAttachShader(p, shader(GL_FRAGMENT_SHADER, fs));
			glLinkProgram(p); glGetProgramiv(p, GL_LINK_STATUS, &ok); if (!ok) { fprintf(stderr, "link\n"); return 2; }
			glGenTextures(1, &t); glBindTexture(GL_TEXTURE_2D, t); glTexStorage2D(GL_TEXTURE_2D, 1, GL_RGBA8, SIZE, SIZE);
			glGenFramebuffers(1, &f); glBindFramebuffer(GL_FRAMEBUFFER, f);
			glFramebufferTexture2D(GL_FRAMEBUFFER, GL_COLOR_ATTACHMENT0, GL_TEXTURE_2D, t, 0);
			glGenVertexArrays(1, &v); glBindVertexArray(v); glUseProgram(p); glViewport(0, 0, SIZE, SIZE);
		}
		glClearColor(1, 0, 0, 1); glClear(GL_COLOR_BUFFER_BIT);
		for (int i = 0; i < draws; i++) glDrawArrays(GL_TRIANGLES, 0, GRID * GRID * 6);
		glReadPixels(0, 0, SIZE, SIZE, GL_RGBA, GL_UNSIGNED_BYTE, px);
		int bad = glGetError() != GL_NO_ERROR;
		for (int i = 0; i < SIZE * SIZE; i++) bad += px[i * 4] != 0 || px[i * 4 + 1] != 255 || px[i * 4 + 2] != (i % SIZE & 255);
		frames++; wrong += bad != 0;
		if (keep) continue;
		eglMakeCurrent(d, EGL_NO_SURFACE, EGL_NO_SURFACE, EGL_NO_CONTEXT); eglDestroyContext(d, x);
	}
	printf("%d %d\n", frames, wrong);
	return wrong != 0;
}
