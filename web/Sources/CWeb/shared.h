#pragma once
#include "include/cweb.h"
#include <wpe/webkit.h>
#include <wpe/wpe-platform.h>

/* The display that WebKit is told of; pages are views on it. */
WPEDisplay *cw_display(void);
struct cw_page {
    WebKitWebView *web;
    WPEView *view;
    WPEToplevel *window;
    WebKitNetworkSession *session;
    WebKitUserContentManager *content;
    WebKitInputMethodContext *method;
    cw_page_events tell;
    char *target, *typed_around;
    /* Of the page that is seen. WebKit tells the one that is asked for, while the old page still shows. */
    char *address;
    /* Notifications that are still there, by their number. */
    GHashTable *notices;
    /* What a site showed that could not prove who it is. */
    GTlsCertificate *refused;
    cw_typing typing;
    double press_x, press_y, scale;
    /* What was given to be drawn, and what is seen. */
    WPEBuffer *pending, *shown;
    bool is_fullscreen;
    /* How large the page asked its window to be. */
    int wanted_width, wanted_height;
    /* Scripts and styles of each world, to take them away again. */
    GHashTable *worlds;
    void *ask_context;
    void (*asks)(void *, const char *name, const char *json, cw_reply *);
};
void cw_view_set_page(WPEView *, cw_page *);
WebKitInputMethodContext *cw_method_new(cw_page *);
void cw_method_leave(WebKitInputMethodContext *);
