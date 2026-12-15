#include <cstdlib>
#include <cstring>
#include <ctime>

#include "canvas.h"
#include "include/core/SkAnnotation.h"
#include "include/core/SkData.h"
#include "include/core/SkDocument.h"
#include "include/core/SkStream.h"
#include "include/docs/SkPDFDocument.h"
#include "include/docs/SkPDFJpegHelpers.h"

struct mg_pdf {
    SkDynamicMemoryWStream stream;
    sk_sp<SkDocument> document;
    mg_canvas page;
    bool is_on_page = false;
};

static SkPDF::DateTime now() {
    time_t t = time(nullptr);
    struct tm utc;
    gmtime_r(&t, &utc);
    SkPDF::DateTime d{};
    d.fTimeZoneMinutes = 0;
    d.fYear = uint16_t(utc.tm_year + 1900);
    d.fMonth = uint8_t(utc.tm_mon + 1);
    d.fDayOfWeek = uint8_t(utc.tm_wday);
    d.fDay = uint8_t(utc.tm_mday);
    d.fHour = uint8_t(utc.tm_hour);
    d.fMinute = uint8_t(utc.tm_min);
    d.fSecond = uint8_t(utc.tm_sec);
    return d;
}

mg_pdf *mg_pdf_create(const char *title, const char *author) {
    auto *pdf = new mg_pdf;
    SkPDF::Metadata meta = SkPDF::JPEG::MetadataWithCallbacks();
    if (title) meta.fTitle = title;
    if (author) meta.fAuthor = author;
    meta.fCreator = "Larkspur";
    meta.fProducer = "Larkspur";
    meta.fCreation = meta.fModified = now();
    // Pictures of blurred or shaded parts are made at print resolution.
    meta.fRasterDPI = 300;
    pdf->document = SkPDF::MakeDocument(&pdf->stream, meta);
    if (!pdf->document) {
        delete pdf;
        return nullptr;
    }
    return pdf;
}

mg_canvas *mg_pdf_begin_page(mg_pdf *pdf, float width, float height) {
    if (!pdf || pdf->is_on_page || width <= 0 || height <= 0) return nullptr;
    SkCanvas *canvas = pdf->document->beginPage(width, height);
    if (!canvas) return nullptr;
    pdf->page.direct = canvas;
    pdf->is_on_page = true;
    return &pdf->page;
}

void mg_pdf_end_page(mg_pdf *pdf) {
    if (!pdf || !pdf->is_on_page) return;
    pdf->document->endPage();
    pdf->page.direct = nullptr;
    pdf->is_on_page = false;
}

void *mg_pdf_finish(mg_pdf *pdf, size_t *size) {
    if (size) *size = 0;
    if (!pdf) return nullptr;
    mg_pdf_end_page(pdf);
    pdf->document->close();
    pdf->document.reset();
    const size_t length = pdf->stream.bytesWritten();
    void *out = length ? malloc(length) : nullptr;
    if (out) {
        pdf->stream.copyTo(out);
        if (size) *size = length;
    }
    delete pdf;
    return out;
}

void mg_pdf_free(void *data) { free(data); }

void mg_canvas_link(mg_canvas *c, mg_rect rect, const char *url) {
    // Only a page of a PDF document keeps it; on the screen it is nothing.
    if (!c->direct || !url || !*url) return;
    SkAnnotateRectWithURL(c->direct, to_sk(rect), SkData::MakeWithCString(url).get());
}
