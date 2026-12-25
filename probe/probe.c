// Probe for slice UI1: does the prebuilt impeller.dll draw on this machine?
// Modes: "text" (paragraph, no window), "gl" (OpenGL ES through SDL, owned
// framebuffer, readback), "vk" (Vulkan context creation only).
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include <SDL3/SDL.h>
#include <SDL3/SDL_vulkan.h>
#include "impeller.h"

#define GL_FRAMEBUFFER 0x8D40
#define GL_RENDERBUFFER 0x8D41
#define GL_COLOR_ATTACHMENT0 0x8CE0
#define GL_DEPTH_STENCIL_ATTACHMENT 0x821A
#define GL_DEPTH_ATTACHMENT 0x8D00
#define GL_STENCIL_ATTACHMENT 0x8D20
#define GL_DEPTH24_STENCIL8 0x88F0
#define GL_TEXTURE_2D 0x0DE1
#define GL_RGBA 0x1908
#define GL_RGBA8 0x8058
#define GL_UNSIGNED_BYTE 0x1401
#define GL_FRAMEBUFFER_COMPLETE 0x8CD5
#define GL_VERSION 0x1F02
#define GL_RENDERER 0x1F01
#define GL_VENDOR 0x1F00
#define GL_TEXTURE_MIN_FILTER 0x2801
#define GL_TEXTURE_MAG_FILTER 0x2800
#define GL_LINEAR 0x2601

typedef const unsigned char* (*fn_GetString)(unsigned);
typedef void (*fn_Gen)(int, unsigned*);
typedef void (*fn_Bind)(unsigned, unsigned);
typedef void (*fn_TexImage2D)(unsigned, int, int, int, int, int, unsigned, unsigned, const void*);
typedef void (*fn_TexParameteri)(unsigned, unsigned, int);
typedef void (*fn_FramebufferTexture2D)(unsigned, unsigned, unsigned, unsigned, int);
typedef void (*fn_RenderbufferStorage)(unsigned, unsigned, int, int);
typedef void (*fn_FramebufferRenderbuffer)(unsigned, unsigned, unsigned, unsigned);
typedef unsigned (*fn_CheckFramebufferStatus)(unsigned);
typedef void (*fn_ReadPixels)(int, int, int, int, unsigned, unsigned, void*);
typedef void (*fn_Void)(void);
typedef unsigned (*fn_GetError)(void);

static void* gl_resolver(const char* name, void* user) {
  (void)user;
  return (void*)SDL_GL_GetProcAddress(name);
}

static void* vk_resolver(void* instance, const char* name, void* user) {
  typedef void* (*gipa)(void*, const char*);
  gipa f = (gipa)user;
  return f(instance, name);
}

static ImpellerParagraph make_paragraph(float width) {
  static const char* text =
      "Impeller from C \xE2\x80\x94 \xD0\x9F\xD1\x80\xD0\xB8\xD0\xB2\xD0\xB5\xD1\x82, "
      "\xE6\x97\xA5\xE6\x9C\xAC\xE8\xAA\x9E, \xD9\x85\xD8\xB1\xD8\xAD\xD8\xA8\xD8\xA7";
  ImpellerTypographyContext tc = ImpellerTypographyContextNew();
  if (!tc) { printf("typography context: NULL\n"); return NULL; }
  ImpellerParagraphStyle style = ImpellerParagraphStyleNew();
  ImpellerPaint black = ImpellerPaintNew();
  ImpellerColor c = {0.0f, 0.0f, 0.0f, 1.0f};
  ImpellerPaintSetColor(black, &c);
  ImpellerParagraphStyleSetForeground(style, black);
  ImpellerParagraphStyleSetFontSize(style, 24.0f);
  ImpellerParagraphBuilder pb = ImpellerParagraphBuilderNew(tc);
  ImpellerParagraphBuilderPushStyle(pb, style);
  ImpellerParagraphBuilderAddText(pb, (const uint8_t*)text, (uint32_t)strlen(text));
  ImpellerParagraph p = ImpellerParagraphBuilderBuildParagraphNew(pb, width);
  ImpellerParagraphBuilderRelease(pb);
  ImpellerPaintRelease(black);
  ImpellerParagraphStyleRelease(style);
  ImpellerTypographyContextRelease(tc);
  if (!p) { printf("paragraph: NULL\n"); return NULL; }
  printf("paragraph at width %.0f: height %.2f longest-line %.2f lines %u\n", width,
         ImpellerParagraphGetHeight(p), ImpellerParagraphGetLongestLineWidth(p),
         ImpellerParagraphGetLineCount(p));
  return p;
}

static int mode_text(void) {
  ImpellerParagraph wide = make_paragraph(2000.0f);
  ImpellerParagraph narrow = make_paragraph(120.0f);
  int ok = wide && narrow && ImpellerParagraphGetLineCount(wide) == 1 &&
           ImpellerParagraphGetLineCount(narrow) > 1;
  ImpellerParagraphRelease(wide);
  ImpellerParagraphRelease(narrow);
  printf("text: %s\n", ok ? "OK" : "FAILED");
  return ok ? 0 : 1;
}

static int mode_gl(int es_major, int es_minor) {
  enum { W = 400, H = 300 };
  if (!SDL_Init(SDL_INIT_VIDEO)) { printf("SDL_Init: %s\n", SDL_GetError()); return 1; }
  printf("video driver: %s\n", SDL_GetCurrentVideoDriver());
  SDL_GL_SetAttribute(SDL_GL_CONTEXT_PROFILE_MASK, SDL_GL_CONTEXT_PROFILE_ES);
  SDL_GL_SetAttribute(SDL_GL_CONTEXT_MAJOR_VERSION, es_major);
  SDL_GL_SetAttribute(SDL_GL_CONTEXT_MINOR_VERSION, es_minor);
  SDL_GL_SetAttribute(SDL_GL_STENCIL_SIZE, 8);
  SDL_Window* win = SDL_CreateWindow("probe", W, H, SDL_WINDOW_OPENGL | SDL_WINDOW_HIDDEN);
  if (!win) { printf("SDL_CreateWindow: %s\n", SDL_GetError()); return 1; }
  SDL_GLContext glc = SDL_GL_CreateContext(win);
  if (!glc) { printf("SDL_GL_CreateContext (ES %d.%d): %s\n", es_major, es_minor, SDL_GetError()); return 2; }
  fn_GetString GetString = (fn_GetString)SDL_GL_GetProcAddress("glGetString");
  printf("GL_VERSION: %s\nGL_RENDERER: %s\nGL_VENDOR: %s\n", GetString(GL_VERSION),
         GetString(GL_RENDERER), GetString(GL_VENDOR));

  ImpellerContext ctx = ImpellerContextCreateOpenGLESNew(IMPELLER_VERSION, gl_resolver, NULL);
  if (!ctx) { printf("ImpellerContextCreateOpenGLESNew: NULL\n"); return 3; }
  printf("impeller GLES context: ok\n");

  fn_Gen GenFramebuffers = (fn_Gen)SDL_GL_GetProcAddress("glGenFramebuffers");
  fn_Gen GenTextures = (fn_Gen)SDL_GL_GetProcAddress("glGenTextures");
  fn_Gen GenRenderbuffers = (fn_Gen)SDL_GL_GetProcAddress("glGenRenderbuffers");
  fn_Bind BindFramebuffer = (fn_Bind)SDL_GL_GetProcAddress("glBindFramebuffer");
  fn_Bind BindTexture = (fn_Bind)SDL_GL_GetProcAddress("glBindTexture");
  fn_Bind BindRenderbuffer = (fn_Bind)SDL_GL_GetProcAddress("glBindRenderbuffer");
  fn_TexImage2D TexImage2D = (fn_TexImage2D)SDL_GL_GetProcAddress("glTexImage2D");
  fn_TexParameteri TexParameteri = (fn_TexParameteri)SDL_GL_GetProcAddress("glTexParameteri");
  fn_FramebufferTexture2D FramebufferTexture2D = (fn_FramebufferTexture2D)SDL_GL_GetProcAddress("glFramebufferTexture2D");
  fn_RenderbufferStorage RenderbufferStorage = (fn_RenderbufferStorage)SDL_GL_GetProcAddress("glRenderbufferStorage");
  fn_FramebufferRenderbuffer FramebufferRenderbuffer = (fn_FramebufferRenderbuffer)SDL_GL_GetProcAddress("glFramebufferRenderbuffer");
  fn_CheckFramebufferStatus CheckFramebufferStatus = (fn_CheckFramebufferStatus)SDL_GL_GetProcAddress("glCheckFramebufferStatus");
  fn_ReadPixels ReadPixels = (fn_ReadPixels)SDL_GL_GetProcAddress("glReadPixels");
  fn_Void Finish = (fn_Void)SDL_GL_GetProcAddress("glFinish");
  fn_GetError GetError = (fn_GetError)SDL_GL_GetProcAddress("glGetError");

  unsigned fbo = 0, tex = 0, rbo = 0;
  GenFramebuffers(1, &fbo);
  GenTextures(1, &tex);
  GenRenderbuffers(1, &rbo);
  BindTexture(GL_TEXTURE_2D, tex);
  TexImage2D(GL_TEXTURE_2D, 0, GL_RGBA, W, H, 0, GL_RGBA, GL_UNSIGNED_BYTE, NULL);
  TexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MIN_FILTER, GL_LINEAR);
  TexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MAG_FILTER, GL_LINEAR);
  BindRenderbuffer(GL_RENDERBUFFER, rbo);
  RenderbufferStorage(GL_RENDERBUFFER, GL_DEPTH24_STENCIL8, W, H);
  BindFramebuffer(GL_FRAMEBUFFER, fbo);
  FramebufferTexture2D(GL_FRAMEBUFFER, GL_COLOR_ATTACHMENT0, GL_TEXTURE_2D, tex, 0);
  FramebufferRenderbuffer(GL_FRAMEBUFFER, GL_DEPTH_ATTACHMENT, GL_RENDERBUFFER, rbo);
  FramebufferRenderbuffer(GL_FRAMEBUFFER, GL_STENCIL_ATTACHMENT, GL_RENDERBUFFER, rbo);
  unsigned status = CheckFramebufferStatus(GL_FRAMEBUFFER);
  printf("owned framebuffer %u: status 0x%X (%s), glGetError 0x%X\n", fbo, status,
         status == GL_FRAMEBUFFER_COMPLETE ? "complete" : "INCOMPLETE", GetError());

  ImpellerParagraph para = make_paragraph(380.0f);
  ImpellerDisplayListBuilder b = ImpellerDisplayListBuilderNew(NULL);
  ImpellerPaint paint = ImpellerPaintNew();
  ImpellerColor white = {1.0f, 1.0f, 1.0f, 1.0f};
  ImpellerPaintSetColor(paint, &white);
  ImpellerDisplayListBuilderDrawPaint(b, paint);
  ImpellerColor red = {0.85f, 0.1f, 0.1f, 1.0f};
  ImpellerPaintSetColor(paint, &red);
  ImpellerRect box = {10, 10, 100, 100};
  ImpellerDisplayListBuilderDrawRect(b, &box, paint);
  ImpellerPoint at = {10, 130};
  if (para) ImpellerDisplayListBuilderDrawParagraph(b, para, &at);
  ImpellerDisplayList dl = ImpellerDisplayListBuilderCreateDisplayListNew(b);
  ImpellerPaintRelease(paint);
  ImpellerDisplayListBuilderRelease(b);

  ImpellerISize size = {W, H};
  ImpellerSurface surf = ImpellerSurfaceCreateWrappedFBONew(ctx, fbo, kImpellerPixelFormatRGBA8888, &size);
  if (!surf) { printf("ImpellerSurfaceCreateWrappedFBONew: NULL\n"); return 4; }
  bool drew = ImpellerSurfaceDrawDisplayList(surf, dl);
  printf("draw into owned framebuffer: %s\n", drew ? "true" : "false");
  Finish();
  BindFramebuffer(GL_FRAMEBUFFER, fbo);
  unsigned char* px = (unsigned char*)malloc(W * H * 4);
  memset(px, 0x7F, W * H * 4);
  ReadPixels(0, 0, W, H, GL_RGBA, GL_UNSIGNED_BYTE, px);
  printf("glReadPixels glGetError 0x%X\n", GetError());
#define PX(x, y) px[((y) * W + (x)) * 4], px[((y) * W + (x)) * 4 + 1], px[((y) * W + (x)) * 4 + 2], px[((y) * W + (x)) * 4 + 3]
  printf("pixel at buffer (60,60): %u %u %u %u\n", PX(60, 60));
  printf("pixel at buffer (60,%d): %u %u %u %u\n", H - 1 - 60, PX(60, H - 1 - 60));
  printf("pixel at buffer (390,150): %u %u %u %u\n", PX(390, 150));
  // Which rows hold the rectangle and the text tells the orientation of the buffer.
  int red_top = 0, red_bottom = 0, ink_top = 0, ink_bottom = 0;
  for (int y = 0; y < H; y++)
    for (int x = 0; x < W; x++) {
      unsigned char* p = px + (y * W + x) * 4;
      int is_red = p[0] > 180 && p[1] < 80 && p[2] < 80;
      int is_ink = p[0] < 100 && p[1] < 100 && p[2] < 100;
      if (y < H / 2) { red_top += is_red; ink_top += is_ink; } else { red_bottom += is_red; ink_bottom += is_ink; }
    }
  printf("red pixels: rows 0..%d %d, rows %d..%d %d (rectangle is 10000)\n", H / 2 - 1, red_top, H / 2, H - 1, red_bottom);
  printf("dark pixels: rows 0..%d %d, rows %d..%d %d\n", H / 2 - 1, ink_top, H / 2, H - 1, ink_bottom);
  free(px);
  ImpellerSurfaceRelease(surf);

  // Once to the window's own framebuffer, then a swap.
  BindFramebuffer(GL_FRAMEBUFFER, 0);
  ImpellerSurface wsurf = ImpellerSurfaceCreateWrappedFBONew(ctx, 0, kImpellerPixelFormatRGBA8888, &size);
  bool wdrew = wsurf && ImpellerSurfaceDrawDisplayList(wsurf, dl);
  bool swapped = SDL_GL_SwapWindow(win);
  printf("draw to window framebuffer: %s, swap: %s\n", wdrew ? "true" : "false", swapped ? "true" : "false");
  ImpellerSurfaceRelease(wsurf);

  ImpellerParagraphRelease(para);
  ImpellerDisplayListRelease(dl);
  ImpellerContextRelease(ctx);
  SDL_GL_DestroyContext(glc);
  SDL_DestroyWindow(win);
  SDL_Quit();
  printf("gl: done\n");
  return 0;
}

static int mode_vk(void) {
  if (!SDL_Init(SDL_INIT_VIDEO)) { printf("SDL_Init: %s\n", SDL_GetError()); return 1; }
  if (!SDL_Vulkan_LoadLibrary(NULL)) { printf("SDL_Vulkan_LoadLibrary: %s\n", SDL_GetError()); return 2; }
  ImpellerContextVulkanSettings s;
  memset(&s, 0, sizeof s);
  s.user_data = (void*)SDL_Vulkan_GetVkGetInstanceProcAddr();
  s.proc_address_callback = vk_resolver;
  s.enable_vulkan_validation = false;
  ImpellerContext ctx = ImpellerContextCreateVulkanNew(IMPELLER_VERSION, &s);
  printf("impeller Vulkan context: %s\n", ctx ? "ok" : "NULL");
  ImpellerContextRelease(ctx);
  SDL_Quit();
  return ctx ? 0 : 3;
}

int main(int argc, char** argv) {
  setvbuf(stdout, NULL, _IONBF, 0);
  printf("ImpellerGetVersion 0x%X, header IMPELLER_VERSION 0x%X\n", ImpellerGetVersion(), (unsigned)IMPELLER_VERSION);
  const char* mode = argc > 1 ? argv[1] : "text";
  if (!strcmp(mode, "text")) return mode_text();
  if (!strcmp(mode, "gl")) return mode_gl(argc > 2 ? atoi(argv[2]) : 3, argc > 3 ? atoi(argv[3]) : 0);
  if (!strcmp(mode, "vk")) return mode_vk();
  return 64;
}
