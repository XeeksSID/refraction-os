#include "pdf_engine.h"
#include <mupdf/fitz.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

struct SidPdfDoc {
    fz_context *ctx;
    fz_document *doc;
    int page_count;
    SidPageSize *page_sizes;
};

static void write_err(char *buf, size_t len, const char *msg) {
    if (buf && len > 0) {
        snprintf(buf, len, "%s", msg ? msg : "Unknown PDF error");
    }
}

static SidPdfDoc *open_internal(const char *utf8_path, size_t store_limit, int load_sizes,
                                char *err_buf, size_t err_len) {
    if (!utf8_path || !*utf8_path) {
        write_err(err_buf, err_len, "Empty file path");
        return NULL;
    }

    SidPdfDoc *pdf = (SidPdfDoc *)calloc(1, sizeof(SidPdfDoc));
    if (!pdf) {
        write_err(err_buf, err_len, "Out of memory");
        return NULL;
    }

    pdf->ctx = fz_new_context(NULL, NULL, store_limit);
    if (!pdf->ctx) {
        free(pdf);
        write_err(err_buf, err_len, "Failed to create MuPDF context");
        return NULL;
    }

    fz_try(pdf->ctx) {
        fz_register_document_handlers(pdf->ctx);
        pdf->doc = fz_open_document(pdf->ctx, utf8_path);
        pdf->page_count = fz_count_pages(pdf->ctx, pdf->doc);

        if (load_sizes && pdf->page_count > 0) {
            pdf->page_sizes = (SidPageSize *)calloc((size_t)pdf->page_count, sizeof(SidPageSize));
            if (!pdf->page_sizes) {
                fz_throw(pdf->ctx, FZ_ERROR_GENERIC, "Out of memory allocating page metrics");
            }
            for (int i = 0; i < pdf->page_count; ++i) {
                fz_page *page = fz_load_page(pdf->ctx, pdf->doc, i);
                fz_rect bounds = fz_bound_page(pdf->ctx, page);
                pdf->page_sizes[i].width = bounds.x1 - bounds.x0;
                pdf->page_sizes[i].height = bounds.y1 - bounds.y0;
                fz_drop_page(pdf->ctx, page);
            }
        }
    }
    fz_catch(pdf->ctx) {
        write_err(err_buf, err_len, fz_caught_message(pdf->ctx));
        sid_pdf_close(pdf);
        return NULL;
    }

    return pdf;
}

SidPdfDoc *sid_pdf_open(const char *utf8_path, char *err_buf, size_t err_len) {
    return open_internal(utf8_path, 64 * 1024 * 1024, 1, err_buf, err_len);
}

SidPdfDoc *sid_pdf_open_search_handle(const char *utf8_path, char *err_buf, size_t err_len) {
    return open_internal(utf8_path, 16 * 1024 * 1024, 0, err_buf, err_len);
}

void sid_pdf_close(SidPdfDoc *pdf) {
    if (!pdf) return;
    if (pdf->doc && pdf->ctx) {
        fz_drop_document(pdf->ctx, pdf->doc);
    }
    if (pdf->ctx) {
        fz_drop_context(pdf->ctx);
    }
    free(pdf->page_sizes);
    free(pdf);
}

int sid_pdf_page_count(const SidPdfDoc *pdf) {
    return pdf ? pdf->page_count : 0;
}

SidPageSize sid_pdf_page_size(const SidPdfDoc *pdf, int page_index) {
    SidPageSize fallback = { 595.0f, 842.0f };
    if (!pdf || !pdf->page_sizes || page_index < 0 || page_index >= pdf->page_count) {
        return fallback;
    }
    return pdf->page_sizes[page_index];
}

int sid_pdf_render_page(SidPdfDoc *pdf, int page_index, float scale, SidRenderedPage *out) {
    if (!pdf || !pdf->ctx || !pdf->doc || !out) return 0;
    if (page_index < 0 || page_index >= pdf->page_count) return 0;

    memset(out, 0, sizeof(*out));
    fz_pixmap *pix = NULL;
    fz_var(pix);

    fz_try(pdf->ctx) {
        fz_matrix ctm = fz_scale(scale, scale);
        pix = fz_new_pixmap_from_page_number(
            pdf->ctx, pdf->doc, page_index, ctm, fz_device_rgb(pdf->ctx), 0
        );
        int w = fz_pixmap_width(pdf->ctx, pix);
        int h = fz_pixmap_height(pdf->ctx, pix);
        int stride = fz_pixmap_stride(pdf->ctx, pix);
        size_t total_bytes = (size_t)stride * (size_t)h;

        uint8_t *buf = (uint8_t *)malloc(total_bytes);
        if (!buf) {
            fz_throw(pdf->ctx, FZ_ERROR_GENERIC, "Out of memory for rendered page");
        }
        memcpy(buf, fz_pixmap_samples(pdf->ctx, pix), total_bytes);

        out->pixels = buf;
        out->width = w;
        out->height = h;
        out->stride = stride;
    }
    fz_always(pdf->ctx) {
        if (pix) fz_drop_pixmap(pdf->ctx, pix);
    }
    fz_catch(pdf->ctx) {
        free(out->pixels);
        memset(out, 0, sizeof(*out));
        return 0;
    }

    return 1;
}

int sid_pdf_render_region(
    SidPdfDoc *pdf,
    int page_index,
    float scale,
    int clip_x,
    int clip_y,
    int clip_w,
    int clip_h,
    SidRenderedPage *out
) {
    if (!pdf || !pdf->ctx || !pdf->doc || !out) return 0;
    if (page_index < 0 || page_index >= pdf->page_count) return 0;
    if (clip_w <= 0 || clip_h <= 0) return 0;

    memset(out, 0, sizeof(*out));
    fz_page *page = NULL;
    fz_pixmap *pix = NULL;
    fz_device *dev = NULL;
    fz_var(page);
    fz_var(pix);
    fz_var(dev);

    fz_try(pdf->ctx) {
        page = fz_load_page(pdf->ctx, pdf->doc, page_index);
        fz_rect pb = fz_bound_page(pdf->ctx, page);
        fz_matrix ctm = fz_pre_translate(fz_scale(scale, scale), -pb.x0, -pb.y0);
        fz_irect bbox = { clip_x, clip_y, clip_x + clip_w, clip_y + clip_h };

        pix = fz_new_pixmap_with_bbox(pdf->ctx, fz_device_rgb(pdf->ctx), bbox, NULL, 0);
        fz_clear_pixmap_with_value(pdf->ctx, pix, 255);
        dev = fz_new_draw_device(pdf->ctx, fz_identity, pix);
        fz_run_page(pdf->ctx, page, dev, ctm, NULL);
        fz_close_device(pdf->ctx, dev);
        fz_drop_device(pdf->ctx, dev);
        dev = NULL;

        int w = fz_pixmap_width(pdf->ctx, pix);
        int h = fz_pixmap_height(pdf->ctx, pix);
        int stride = fz_pixmap_stride(pdf->ctx, pix);
        size_t total_bytes = (size_t)stride * (size_t)h;

        uint8_t *buf = (uint8_t *)malloc(total_bytes);
        if (!buf) {
            fz_throw(pdf->ctx, FZ_ERROR_GENERIC, "Out of memory for loupe tile");
        }
        memcpy(buf, fz_pixmap_samples(pdf->ctx, pix), total_bytes);

        out->pixels = buf;
        out->width = w;
        out->height = h;
        out->stride = stride;
    }
    fz_always(pdf->ctx) {
        if (dev) fz_drop_device(pdf->ctx, dev);
        if (pix) fz_drop_pixmap(pdf->ctx, pix);
        if (page) fz_drop_page(pdf->ctx, page);
    }
    fz_catch(pdf->ctx) {
        free(out->pixels);
        memset(out, 0, sizeof(*out));
        return 0;
    }

    return 1;
}

void sid_pdf_free_buffer(void *pixels) {
    free(pixels);
}

int sid_pdf_extract_page_chars(SidPdfDoc *pdf, int page_index, SidPageText *out) {
    if (!out) return 0;
    memset(out, 0, sizeof(*out));
    if (!pdf || !pdf->ctx || !pdf->doc) return 0;
    if (page_index < 0 || page_index >= pdf->page_count) return 0;

    fz_page *page = NULL;
    fz_stext_page *stext = NULL;
    fz_stext_options opts = { 0 };
    int cap = 0;
    fz_var(page);
    fz_var(stext);

    fz_try(pdf->ctx) {
        page = fz_load_page(pdf->ctx, pdf->doc, page_index);
        fz_rect pb = fz_bound_page(pdf->ctx, page);
        stext = fz_new_stext_page_from_page(pdf->ctx, page, &opts);

        int line_id = 0;
        for (fz_stext_block *blk = stext->first_block; blk; blk = blk->next) {
            if (blk->type != FZ_STEXT_BLOCK_TEXT) continue;
            for (fz_stext_line *line = blk->u.t.first_line; line; line = line->next) {
                for (fz_stext_char *ch = line->first_char; ch; ch = ch->next) {
                    if (out->count >= cap) {
                        int next = (cap == 0) ? 1024 : (cap * 2);
                        SidCharInfo *grown = (SidCharInfo *)realloc(
                            out->chars, (size_t)next * sizeof(SidCharInfo)
                        );
                        if (!grown) {
                            fz_throw(pdf->ctx, FZ_ERROR_GENERIC, "Out of memory");
                        }
                        out->chars = grown;
                        cap = next;
                    }
                    fz_rect qr = fz_rect_from_quad(ch->quad);
                    SidCharInfo ci;
                    ci.cp = (uint32_t)ch->c;
                    ci.rect.x0 = qr.x0 - pb.x0;
                    ci.rect.y0 = qr.y0 - pb.y0;
                    ci.rect.x1 = qr.x1 - pb.x0;
                    ci.rect.y1 = qr.y1 - pb.y0;
                    ci.line_id = line_id;
                    out->chars[out->count++] = ci;
                }
                ++line_id;
            }
        }
    }
    fz_always(pdf->ctx) {
        if (stext) fz_drop_stext_page(pdf->ctx, stext);
        if (page) fz_drop_page(pdf->ctx, page);
    }
    fz_catch(pdf->ctx) {
        sid_pdf_free_page_text(out);
        return 0;
    }

    return 1;
}

void sid_pdf_free_page_text(SidPageText *txt) {
    if (!txt) return;
    free(txt->chars);
    memset(txt, 0, sizeof(*txt));
}

static void collect_outline_nodes(
    fz_context *ctx,
    fz_document *doc,
    fz_outline *node,
    int level,
    SidOutlineList *out,
    int *cap
) {
    for (; node != NULL; node = node->next) {
        int page_num = fz_page_number_from_location(ctx, doc, node->page);
        if (page_num < 0 && node->uri && !fz_is_external_link(ctx, node->uri)) {
            fz_try(ctx) {
                fz_location loc = fz_resolve_link(ctx, doc, node->uri, NULL, NULL);
                page_num = fz_page_number_from_location(ctx, doc, loc);
            }
            fz_catch(ctx) {
                page_num = -1;
            }
        }

        if (node->title && *node->title) {
            if (out->count >= *cap) {
                int next = (*cap == 0) ? 64 : (*cap * 2);
                SidOutlineEntry *grown = (SidOutlineEntry *)realloc(
                    out->entries, (size_t)next * sizeof(SidOutlineEntry)
                );
                if (!grown) return;
                out->entries = grown;
                *cap = next;
            }
            size_t len = strlen(node->title) + 1;
            char *copy = (char *)malloc(len);
            if (copy) {
                memcpy(copy, node->title, len);
                out->entries[out->count].title = copy;
                out->entries[out->count].page_index = page_num;
                out->entries[out->count].level = level;
                out->count++;
            }
        }

        if (node->down) {
            collect_outline_nodes(ctx, doc, node->down, level + 1, out, cap);
        }
    }
}

int sid_pdf_get_outline(SidPdfDoc *pdf, SidOutlineList *out) {
    if (!out) return 0;
    memset(out, 0, sizeof(*out));
    if (!pdf || !pdf->ctx || !pdf->doc) return 0;

    fz_outline *root = NULL;
    fz_var(root);

    fz_try(pdf->ctx) {
        root = fz_load_outline(pdf->ctx, pdf->doc);
        if (root) {
            int cap = 0;
            collect_outline_nodes(pdf->ctx, pdf->doc, root, 0, out, &cap);
        }
    }
    fz_always(pdf->ctx) {
        if (root) fz_drop_outline(pdf->ctx, root);
    }
    fz_catch(pdf->ctx) {
        sid_pdf_free_outline(out);
        return 0;
    }

    return 1;
}

void sid_pdf_free_outline(SidOutlineList *out) {
    if (!out) return;
    for (int i = 0; i < out->count; ++i) {
        free(out->entries[i].title);
    }
    free(out->entries);
    memset(out, 0, sizeof(*out));
}

typedef struct PageChar {
    uint32_t cp;
    SidRect rect;
    int line_id;
    int has_rect;
} PageChar;

static inline int is_space_cp(uint32_t cp) {
    return cp == ' ' || cp == '\t' || cp == '\n' || cp == '\r' || cp == 0x00A0;
}

static inline uint32_t fold_cp(uint32_t cp, int case_sensitive) {
    if (case_sensitive) return cp;
    if (cp >= 'A' && cp <= 'Z') return cp + ('a' - 'A');
    if (cp >= 0xC0 && cp <= 0xDE && cp != 0xD7) return cp + 0x20;
    return cp;
}

static int decode_utf8_next(const char **ptr, uint32_t *out_cp) {
    const unsigned char *s = (const unsigned char *)(*ptr);
    if (!s || *s == 0) return 0;
    if (s[0] < 0x80) {
        *out_cp = s[0];
        *ptr += 1;
        return 1;
    } else if ((s[0] & 0xE0) == 0xC0 && (s[1] & 0xC0) == 0x80) {
        *out_cp = ((uint32_t)(s[0] & 0x1F) << 6) | (uint32_t)(s[1] & 0x3F);
        *ptr += 2;
        return 1;
    } else if ((s[0] & 0xF0) == 0xE0 && (s[1] & 0xC0) == 0x80 && (s[2] & 0xC0) == 0x80) {
        *out_cp = ((uint32_t)(s[0] & 0x0F) << 12) |
                  ((uint32_t)(s[1] & 0x3F) << 6) |
                  (uint32_t)(s[2] & 0x3F);
        *ptr += 3;
        return 1;
    } else if ((s[0] & 0xF8) == 0xF0 && (s[1] & 0xC0) == 0x80 &&
               (s[2] & 0xC0) == 0x80 && (s[3] & 0xC0) == 0x80) {
        *out_cp = ((uint32_t)(s[0] & 0x07) << 18) |
                  ((uint32_t)(s[1] & 0x3F) << 12) |
                  ((uint32_t)(s[2] & 0x3F) << 6) |
                  (uint32_t)(s[3] & 0x3F);
        *ptr += 4;
        return 1;
    }
    *out_cp = s[0];
    *ptr += 1;
    return 1;
}

static int build_normalized_needle(const char *utf8_query, int case_sensitive, uint32_t **out_needle) {
    *out_needle = NULL;
    if (!utf8_query || !*utf8_query) return 0;

    size_t max_len = strlen(utf8_query) + 1;
    uint32_t *buf = (uint32_t *)malloc(max_len * sizeof(uint32_t));
    if (!buf) return 0;

    int len = 0;
    int prev_space = 1;
    const char *p = utf8_query;
    uint32_t cp = 0;

    while (decode_utf8_next(&p, &cp)) {
        if (is_space_cp(cp)) {
            if (!prev_space) {
                buf[len++] = ' ';
                prev_space = 1;
            }
        } else {
            buf[len++] = fold_cp(cp, case_sensitive);
            prev_space = 0;
        }
    }

    while (len > 0 && buf[len - 1] == ' ') --len;
    if (len == 0) {
        free(buf);
        return 0;
    }

    *out_needle = buf;
    return len;
}

static int ensure_hit_cap(SidSearchResult *res, int *cap) {
    if (res->hit_count < *cap) return 1;
    int next = (*cap == 0) ? 64 : (*cap * 2);
    SidSearchHit *grown = (SidSearchHit *)realloc(res->hits, (size_t)next * sizeof(SidSearchHit));
    if (!grown) return 0;
    res->hits = grown;
    *cap = next;
    return 1;
}

static int ensure_rect_cap(SidSearchResult *res, int *cap, int extra) {
    if (res->rect_count + extra <= *cap) return 1;
    int next = (*cap == 0) ? 128 : *cap;
    while (next < res->rect_count + extra) next *= 2;
    SidRect *grown = (SidRect *)realloc(res->rects, (size_t)next * sizeof(SidRect));
    if (!grown) return 0;
    res->rects = grown;
    *cap = next;
    return 1;
}

static int append_page_char(PageChar **arr, int *count, int *cap, PageChar pc) {
    if (*count >= *cap) {
        int next = (*cap == 0) ? 2048 : (*cap * 2);
        PageChar *grown = (PageChar *)realloc(*arr, (size_t)next * sizeof(PageChar));
        if (!grown) return 0;
        *arr = grown;
        *cap = next;
    }
    (*arr)[(*count)++] = pc;
    return 1;
}

int sid_pdf_search_document(
    SidPdfDoc *pdf,
    const char *utf8_query,
    int case_sensitive,
    int max_hits,
    const volatile int *cancel_flag,
    SidSearchResult *out
) {
    if (!out) return 0;
    memset(out, 0, sizeof(*out));
    if (!pdf || !pdf->ctx || !pdf->doc) return 0;

    uint32_t *needle = NULL;
    int needle_len = build_normalized_needle(utf8_query, case_sensitive, &needle);
    if (needle_len == 0) return 1;

    if (max_hits <= 0) max_hits = 5000;
    int hit_cap = 0;
    int rect_cap = 0;
    PageChar *pchars = NULL;
    int pchar_cap = 0;
    fz_stext_options opts = { 0 };

    for (int p = 0; p < pdf->page_count; ++p) {
        if (cancel_flag && *cancel_flag) {
            out->cancelled = 1;
            break;
        }
        if (out->hit_count >= max_hits) break;

        fz_page *page = NULL;
        fz_stext_page *stext = NULL;
        fz_rect pbounds = { 0, 0, 0, 0 };
        int pchar_count = 0;
        fz_var(page);
        fz_var(stext);

        fz_try(pdf->ctx) {
            page = fz_load_page(pdf->ctx, pdf->doc, p);
            pbounds = fz_bound_page(pdf->ctx, page);
            stext = fz_new_stext_page_from_page(pdf->ctx, page, &opts);

            int line_id = 0;
            int prev_space = 1;
            for (fz_stext_block *blk = stext->first_block; blk; blk = blk->next) {
                if (blk->type != FZ_STEXT_BLOCK_TEXT) continue;
                for (fz_stext_line *line = blk->u.t.first_line; line; line = line->next) {
                    if (!prev_space) {
                        PageChar sp = { ' ', { 0, 0, 0, 0 }, -1, 0 };
                        if (!append_page_char(&pchars, &pchar_count, &pchar_cap, sp)) {
                            fz_throw(pdf->ctx, FZ_ERROR_GENERIC, "Out of memory");
                        }
                        prev_space = 1;
                    }
                    for (fz_stext_char *ch = line->first_char; ch; ch = ch->next) {
                        uint32_t cp = (uint32_t)ch->c;
                        if (is_space_cp(cp)) {
                            if (!prev_space) {
                                PageChar sp = { ' ', { 0, 0, 0, 0 }, -1, 0 };
                                if (!append_page_char(&pchars, &pchar_count, &pchar_cap, sp)) {
                                    fz_throw(pdf->ctx, FZ_ERROR_GENERIC, "Out of memory");
                                }
                                prev_space = 1;
                            }
                        } else {
                            fz_rect qr = fz_rect_from_quad(ch->quad);
                            PageChar pc;
                            pc.cp = fold_cp(cp, case_sensitive);
                            pc.rect.x0 = qr.x0 - pbounds.x0;
                            pc.rect.y0 = qr.y0 - pbounds.y0;
                            pc.rect.x1 = qr.x1 - pbounds.x0;
                            pc.rect.y1 = qr.y1 - pbounds.y0;
                            pc.line_id = line_id;
                            pc.has_rect = 1;
                            if (!append_page_char(&pchars, &pchar_count, &pchar_cap, pc)) {
                                fz_throw(pdf->ctx, FZ_ERROR_GENERIC, "Out of memory");
                            }
                            prev_space = 0;
                        }
                    }
                    ++line_id;
                }
            }
        }
        fz_always(pdf->ctx) {
            if (stext) fz_drop_stext_page(pdf->ctx, stext);
            if (page) fz_drop_page(pdf->ctx, page);
        }
        fz_catch(pdf->ctx) {
            pchar_count = 0;
        }

        for (int i = 0; i + needle_len <= pchar_count; ++i) {
            if (pchars[i].cp != needle[0]) continue;
            int matched = 1;
            for (int k = 1; k < needle_len; ++k) {
                if (pchars[i + k].cp != needle[k]) {
                    matched = 0;
                    break;
                }
            }
            if (!matched) continue;

            int rect_start = out->rect_count;
            int active_line = -999999;
            SidRect cur = { 0, 0, 0, 0 };
            int has_cur = 0;

            for (int k = 0; k < needle_len; ++k) {
                const PageChar *pc = &pchars[i + k];
                if (!pc->has_rect) continue;
                if (!has_cur) {
                    cur = pc->rect;
                    active_line = pc->line_id;
                    has_cur = 1;
                } else if (pc->line_id == active_line) {
                    if (pc->rect.x0 < cur.x0) cur.x0 = pc->rect.x0;
                    if (pc->rect.y0 < cur.y0) cur.y0 = pc->rect.y0;
                    if (pc->rect.x1 > cur.x1) cur.x1 = pc->rect.x1;
                    if (pc->rect.y1 > cur.y1) cur.y1 = pc->rect.y1;
                } else {
                    if (ensure_rect_cap(out, &rect_cap, 1)) {
                        out->rects[out->rect_count++] = cur;
                    }
                    cur = pc->rect;
                    active_line = pc->line_id;
                }
            }
            if (has_cur && ensure_rect_cap(out, &rect_cap, 1)) {
                out->rects[out->rect_count++] = cur;
            }

            int added_rects = out->rect_count - rect_start;
            if (added_rects > 0 && ensure_hit_cap(out, &hit_cap)) {
                out->hits[out->hit_count].page_index = p;
                out->hits[out->hit_count].rect_offset = rect_start;
                out->hits[out->hit_count].rect_count = added_rects;
                out->hit_count++;
            }

            i += needle_len - 1;
            if (out->hit_count >= max_hits) break;
        }
    }

    free(pchars);
    free(needle);
    return 1;
}

void sid_pdf_free_search_result(SidSearchResult *res) {
    if (!res) return;
    free(res->hits);
    free(res->rects);
    memset(res, 0, sizeof(*res));
}
