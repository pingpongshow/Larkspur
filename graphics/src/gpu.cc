#include "canvas.h"

#include <EGL/egl.h>
#include <EGL/eglext.h>
#include <GLES3/gl3.h>
#include <wayland-egl.h>

#include <cstring>
#include <string>
#include <vector>

#include "include/gpu/ganesh/GrBackendSurface.h"
#include "include/gpu/ganesh/GrDirectContext.h"
#include "include/gpu/ganesh/SkSurfaceGanesh.h"
#include "include/gpu/ganesh/gl/GrGLBackendSurface.h"
#include "include/gpu/ganesh/gl/GrGLDirectContext.h"
#include "include/gpu/ganesh/gl/GrGLInterface.h"
#include "include/gpu/ganesh/gl/egl/GrGLMakeEGLInterface.h"

struct mg_context {
    EGLDisplay display = EGL_NO_DISPLAY;
    EGLConfig config = nullptr;
    EGLContext egl = EGL_NO_CONTEXT;
    sk_sp<GrDirectContext> gr;
    PFNEGLSWAPBUFFERSWITHDAMAGEEXTPROC swap_with_damage = nullptr;
    bool has_buffer_age = false;
    std::string renderer;

    bool lost() const { return gr->abandoned(); }

    ~mg_context() {
        if (gr) {
            // Without a current context Skia cannot free its GPU objects.
            if (eglMakeCurrent(display, EGL_NO_SURFACE, EGL_NO_SURFACE, egl)) gr->releaseResourcesAndAbandonContext();
            else gr->abandonContext();
            gr.reset();
        }
        if (display != EGL_NO_DISPLAY) {
            eglMakeCurrent(display, EGL_NO_SURFACE, EGL_NO_SURFACE, EGL_NO_CONTEXT);
            if (egl != EGL_NO_CONTEXT) eglDestroyContext(display, egl);
            eglTerminate(display);
        }
    }
};

struct mg_window {
    mg_context *context;
    wl_egl_window *native;
    EGLSurface surface;
    int32_t width, height;
    mg_canvas canvas;
};

static bool has_extension(const char *list, const char *name) {
    const size_t n = strlen(name);
    for (const char *p = list; p && (p = strstr(p, name)); p += n) {
        if ((p == list || p[-1] == ' ') && (p[n] == ' ' || p[n] == '\0')) return true;
    }
    return false;
}

mg_context *mg_context_create(void *wl_display) {
    auto c = std::make_unique<mg_context>();
    c->display = eglGetPlatformDisplay(EGL_PLATFORM_WAYLAND_KHR, wl_display, nullptr);
    if (c->display == EGL_NO_DISPLAY || !eglInitialize(c->display, nullptr, nullptr)) return nullptr;
    const EGLint config[] = {
        EGL_SURFACE_TYPE, EGL_WINDOW_BIT, EGL_RENDERABLE_TYPE, EGL_OPENGL_ES3_BIT,
        EGL_RED_SIZE, 8, EGL_GREEN_SIZE, 8, EGL_BLUE_SIZE, 8, EGL_ALPHA_SIZE, 8,
        EGL_STENCIL_SIZE, 8, EGL_NONE,
    };
    // eglChooseConfig sorts deeper colour first, so look for exactly 8 bits.
    EGLint count = 0;
    eglBindAPI(EGL_OPENGL_ES_API);
    if (!eglChooseConfig(c->display, config, nullptr, 0, &count) || count == 0) return nullptr;
    std::vector<EGLConfig> configs(count);
    eglChooseConfig(c->display, config, configs.data(), count, &count);
    for (EGLConfig candidate : configs) {
        EGLint red = 0, alpha = 0;
        eglGetConfigAttrib(c->display, candidate, EGL_RED_SIZE, &red);
        eglGetConfigAttrib(c->display, candidate, EGL_ALPHA_SIZE, &alpha);
        if (red == 8 && alpha == 8) { c->config = candidate; break; }
    }
    if (!c->config) return nullptr;

    const char *extensions = eglQueryString(c->display, EGL_EXTENSIONS);
    if (!has_extension(extensions, "EGL_KHR_surfaceless_context")) return nullptr;
    std::vector<EGLint> attributes = {EGL_CONTEXT_MAJOR_VERSION, 3};
    if (has_extension(extensions, "EGL_EXT_create_context_robustness")) {
        // Report a GPU reset instead of drawing garbage after one.
        attributes.insert(attributes.end(), {EGL_CONTEXT_OPENGL_RESET_NOTIFICATION_STRATEGY_EXT, EGL_LOSE_CONTEXT_ON_RESET_EXT});
    }
    attributes.push_back(EGL_NONE);
    c->egl = eglCreateContext(c->display, c->config, EGL_NO_CONTEXT, attributes.data());
    if (c->egl == EGL_NO_CONTEXT || !eglMakeCurrent(c->display, EGL_NO_SURFACE, EGL_NO_SURFACE, c->egl)) return nullptr;

    auto *name = reinterpret_cast<const char *>(glGetString(GL_RENDERER));
    c->renderer = name ? name : "unknown";
    // Mesa's software GL is slower than Skia's own software drawing.
    if (c->renderer.find("llvmpipe") != std::string::npos || c->renderer.find("softpipe") != std::string::npos) return nullptr;

    c->has_buffer_age = has_extension(extensions, "EGL_EXT_buffer_age") || has_extension(extensions, "EGL_KHR_partial_update");
    if (has_extension(extensions, "EGL_EXT_swap_buffers_with_damage")) {
        c->swap_with_damage = reinterpret_cast<PFNEGLSWAPBUFFERSWITHDAMAGEEXTPROC>(eglGetProcAddress("eglSwapBuffersWithDamageEXT"));
    } else if (has_extension(extensions, "EGL_KHR_swap_buffers_with_damage")) {
        c->swap_with_damage = reinterpret_cast<PFNEGLSWAPBUFFERSWITHDAMAGEEXTPROC>(eglGetProcAddress("eglSwapBuffersWithDamageKHR"));
    }
    c->gr = GrDirectContexts::MakeGL(GrGLInterfaces::MakeEGL());
    return c->gr ? c.release() : nullptr;
}

void mg_context_destroy(mg_context *c) { delete c; }
const char *mg_context_renderer(const mg_context *c) { return c->renderer.c_str(); }

mg_window *mg_window_create(mg_context *c, void *wl_surface, int32_t width, int32_t height) {
    if (width <= 0 || height <= 0) return nullptr;
    wl_egl_window *native = wl_egl_window_create(static_cast<struct wl_surface *>(wl_surface), width, height);
    if (!native) return nullptr;
    EGLSurface surface = eglCreatePlatformWindowSurface(c->display, c->config, native, nullptr);
    if (surface == EGL_NO_SURFACE) {
        wl_egl_window_destroy(native);
        return nullptr;
    }
    return new mg_window{c, native, surface, width, height, {}};
}

void mg_window_destroy(mg_window *w) {
    if (!w) return;
    w->canvas.surface.reset();
    eglMakeCurrent(w->context->display, EGL_NO_SURFACE, EGL_NO_SURFACE, w->context->egl);
    eglDestroySurface(w->context->display, w->surface);
    wl_egl_window_destroy(w->native);
    delete w;
}

void mg_window_resize(mg_window *w, int32_t width, int32_t height) {
    if (width <= 0 || height <= 0 || (width == w->width && height == w->height)) return;
    w->width = width;
    w->height = height;
    wl_egl_window_resize(w->native, width, height, 0, 0);
}

mg_canvas *mg_window_begin(mg_window *w, int32_t *age) {
    mg_context *c = w->context;
    if (c->lost() || !eglMakeCurrent(c->display, w->surface, w->surface, c->egl)) {
        c->gr->abandonContext();
        return nullptr;
    }
    // The toolkit paces frames itself; never block inside the driver.
    eglSwapInterval(c->display, 0);
    EGLint buffer_age = 0;
    if (c->has_buffer_age) eglQuerySurface(c->display, w->surface, EGL_BUFFER_AGE_EXT, &buffer_age);
    *age = buffer_age;

    // Framebuffer 0 now means this window's buffer, which Skia cannot know.
    c->gr->resetContext(kRenderTarget_GrGLBackendState | kView_GrGLBackendState);
    GrGLFramebufferInfo info;
    info.fFBOID = 0;
    info.fFormat = GL_RGBA8;
    auto target = GrBackendRenderTargets::MakeGL(w->width, w->height, 0, 8, info);
    auto props = surface_props();
    w->canvas.surface = SkSurfaces::WrapBackendRenderTarget(
        c->gr.get(), target, kBottomLeft_GrSurfaceOrigin, kRGBA_8888_SkColorType, SkColorSpace::MakeSRGB(), &props);
    return w->canvas.surface ? &w->canvas : nullptr;
}

bool mg_window_end(mg_window *w, const mg_irect *damage, int32_t count) {
    mg_context *c = w->context;
    c->gr->flushAndSubmit(w->canvas.surface.get(), GrSyncCpu::kNo);
    w->canvas.surface.reset();
    EGLBoolean ok;
    if (c->swap_with_damage && count > 0) {
        std::vector<EGLint> rects;
        for (int32_t i = 0; i < count; i++) {
            const mg_irect &r = damage[i];
            rects.insert(rects.end(), {r.x, w->height - r.y - r.height, r.width, r.height}); // EGL's origin is bottom left.
        }
        ok = c->swap_with_damage(c->display, w->surface, rects.data(), count);
    } else {
        ok = eglSwapBuffers(c->display, w->surface);
    }
    if (!ok) c->gr->abandonContext();
    return ok;
}
