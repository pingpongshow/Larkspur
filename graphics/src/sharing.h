/* Pictures that lie on the graphics chip already, made there by somebody else. */
#pragma once
#include <EGL/egl.h>
#include <EGL/eglext.h>
#include <GLES2/gl2.h>
#include <GLES2/gl2ext.h>

#include <cstdint>
#include <cstring>

/* What the kernel says when nobody said how the pixels are arranged. */
static constexpr uint64_t DRM_NO_MODIFIER = 0x00ffffffffffffff;

/* The functions for it, or none of them. Only with the context of the chip in use. */
struct Sharing {
    PFNEGLCREATEIMAGEKHRPROC create = nullptr;
    PFNEGLDESTROYIMAGEKHRPROC destroy = nullptr;
    PFNGLEGLIMAGETARGETTEXTURE2DOESPROC target = nullptr;

    Sharing() {
        const char *egl = eglQueryString(eglGetCurrentDisplay(), EGL_EXTENSIONS), *gl = reinterpret_cast<const char *>(glGetString(GL_EXTENSIONS));
        if (!egl || !gl || !strstr(egl, "EGL_EXT_image_dma_buf_import_modifiers") || !strstr(gl, "GL_OES_EGL_image")) return;
        create = reinterpret_cast<PFNEGLCREATEIMAGEKHRPROC>(eglGetProcAddress("eglCreateImageKHR"));
        destroy = reinterpret_cast<PFNEGLDESTROYIMAGEKHRPROC>(eglGetProcAddress("eglDestroyImageKHR"));
        target = reinterpret_cast<PFNGLEGLIMAGETARGETTEXTURE2DOESPROC>(eglGetProcAddress("glEGLImageTargetTexture2DOES"));
    }
    static const Sharing &shared() { static const Sharing s; return s; }
    bool works() const { return create && destroy && target; }
};
