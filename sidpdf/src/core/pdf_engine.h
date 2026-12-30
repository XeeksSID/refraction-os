#ifndef SID_PDF_ENGINE_H
#define SID_PDF_ENGINE_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct SidPageSize {
    float width;
    float height;
} SidPageSize;

typedef struct SidRect {
    float x0;
    float y0;
    float x1;
    float y1;
} SidRect;

typedef struct SidRenderedPage {
    uint8_t *pixels;
    int width;
    int height;
    int stride;
} SidRenderedPage;

typedef struct SidSearchHit {
    int page_index;
    int rect_offset;
    int rect_count;
} SidSearchHit;

typedef struct SidSearchResult {
    SidSearchHit *hits;
    int hit_count;
    SidRect *rects;
    int rect_count;
    int cancelled;
} SidSearchResult;

typedef struct SidCharInfo {
    uint32_t cp;
    SidRect rect;
    int line_id;
} SidCharInfo;

typedef struct SidPageText {
    SidCharInfo *chars;
    int count;
} SidPageText;

typedef struct SidOutlineEntry {
    char *title;
    int page_index;
    int level;
} SidOutlineEntry;

typedef struct SidOutlineList {
    SidOutlineEntry *entries;
    int count;
} SidOutlineList;

typedef struct SidPdfDoc SidPdfDoc;

SidPdfDoc *sid_pdf_open(const char *utf8_path, char *err_buf, size_t err_len);
SidPdfDoc *sid_pdf_open_search_handle(const char *utf8_path, char *err_buf, size_t err_len);
void sid_pdf_close(SidPdfDoc *pdf);

int sid_pdf_page_count(const SidPdfDoc *pdf);
SidPageSize sid_pdf_page_size(const SidPdfDoc *pdf, int page_index);

int sid_pdf_render_page(SidPdfDoc *pdf, int page_index, float scale, SidRenderedPage *out);
int sid_pdf_render_region(
    SidPdfDoc *pdf,
    int page_index,
    float scale,
    int clip_x,
    int clip_y,
    int clip_w,
    int clip_h,
    SidRenderedPage *out
);
void sid_pdf_free_buffer(void *pixels);

int sid_pdf_extract_page_chars(SidPdfDoc *pdf, int page_index, SidPageText *out);
void sid_pdf_free_page_text(SidPageText *txt);

int sid_pdf_get_outline(SidPdfDoc *pdf, SidOutlineList *out);
void sid_pdf_free_outline(SidOutlineList *out);

int sid_pdf_search_document(
    SidPdfDoc *pdf,
    const char *utf8_query,
    int case_sensitive,
    int max_hits,
    const volatile int *cancel_flag,
    SidSearchResult *out
);
void sid_pdf_free_search_result(SidSearchResult *res);

#ifdef __cplusplus
}
#endif

#endif /* SID_PDF_ENGINE_H */
