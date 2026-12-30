#include "pdf_merger.h"
#include <mupdf/fitz.h>
#include <mupdf/pdf.h>
#include <ctype.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

typedef struct TocEntry {
    const char *name;
    int body_offset;
} TocEntry;

static void write_err(char *buf, size_t len, const char *msg) {
    if (buf && len > 0) {
        snprintf(buf, len, "%s", msg ? msg : "Unknown merge error");
    }
}

static int str_ieq(const char *a, const char *b) {
    if (!a || !b) return 0;
    while (*a && *b) {
        if (tolower((unsigned char)*a) != tolower((unsigned char)*b)) return 0;
        ++a;
        ++b;
    }
    return *a == '\0' && *b == '\0';
}

static int parse_page_range(const char *spec, int total_pages, int **out_pages) {
    *out_pages = NULL;
    if (total_pages <= 0) return 0;

    int cap = total_pages > 16 ? total_pages : 16;
    int *pages = (int *)malloc((size_t)cap * sizeof(int));
    if (!pages) return 0;
    int count = 0;

    while (spec && isspace((unsigned char)*spec)) ++spec;
    if (!spec || !*spec || str_ieq(spec, "all")) {
        for (int i = 0; i < total_pages; ++i) pages[count++] = i;
        *out_pages = pages;
        return count;
    }

    const char *p = spec;
    while (*p) {
        while (*p && (isspace((unsigned char)*p) || *p == ',' || *p == ';')) ++p;
        if (!*p) break;

        char *endptr = NULL;
        long start = strtol(p, &endptr, 10);
        if (endptr == p) {
            while (*p && *p != ',' && *p != ';') ++p;
            continue;
        }
        p = endptr;
        while (isspace((unsigned char)*p)) ++p;

        long end = start;
        if (*p == '-') {
            ++p;
            while (isspace((unsigned char)*p)) ++p;
            long parsed_end = strtol(p, &endptr, 10);
            if (endptr != p) {
                end = parsed_end;
                p = endptr;
            } else {
                end = total_pages;
            }
        }

        if (start < 1) start = 1;
        if (end > total_pages) end = total_pages;
        if (start <= end) {
            for (long idx = start - 1; idx <= end - 1; ++idx) {
                if (count >= cap) {
                    cap *= 2;
                    int *grown = (int *)realloc(pages, (size_t)cap * sizeof(int));
                    if (!grown) {
                        free(pages);
                        return 0;
                    }
                    pages = grown;
                }
                pages[count++] = (int)idx;
            }
        }
    }

    if (count == 0) {
        for (int i = 0; i < total_pages; ++i) pages[count++] = i;
    }

    *out_pages = pages;
    return count;
}

static void escape_pdf_literal(const char *src, char *dst, size_t dst_size) {
    size_t j = 0;
    for (size_t i = 0; src && src[i] && j + 2 < dst_size; ++i) {
        unsigned char c = (unsigned char)src[i];
        if (c == '(' || c == ')' || c == '\\') {
            dst[j++] = '\\';
            dst[j++] = (char)c;
        } else if (c >= 32 && c <= 126) {
            dst[j++] = (char)c;
        } else {
            dst[j++] = '?';
        }
    }
    dst[j] = '\0';
}

int sid_pdf_quick_page_count(const char *utf8_path) {
    if (!utf8_path || !*utf8_path) return 0;
    fz_context *ctx = fz_new_context(NULL, NULL, 16 * 1024 * 1024);
    if (!ctx) return 0;

    int count = 0;
    fz_document *doc = NULL;
    fz_var(doc);

    fz_try(ctx) {
        fz_register_document_handlers(ctx);
        doc = fz_open_document(ctx, utf8_path);
        count = fz_count_pages(ctx, doc);
    }
    fz_always(ctx) {
        if (doc) fz_drop_document(ctx, doc);
    }
    fz_catch(ctx) {
        count = 0;
    }
    fz_drop_context(ctx);
    return count;
}

int sid_pdf_merge(
    const SidMergeItem *items,
    int item_count,
    const char *output_utf8_path,
    int generate_toc,
    char *err_buf,
    size_t err_len
) {
    if (!items || item_count <= 0 || !output_utf8_path || !*output_utf8_path) {
        write_err(err_buf, err_len, "Invalid merge arguments");
        return 0;
    }

    fz_context *ctx = fz_new_context(NULL, NULL, 64 * 1024 * 1024);
    if (!ctx) {
        write_err(err_buf, err_len, "Failed to allocate MuPDF context");
        return 0;
    }

    TocEntry *toc = (TocEntry *)calloc((size_t)item_count, sizeof(TocEntry));
    if (!toc) {
        fz_drop_context(ctx);
        write_err(err_buf, err_len, "Out of memory");
        return 0;
    }

    pdf_document *dst = NULL;
    pdf_document *src = NULL;
    pdf_graft_map *map = NULL;
    pdf_obj *resources = NULL;
    fz_buffer *contents = NULL;
    pdf_obj *page_obj = NULL;
    int *page_list = NULL;
    int success = 0;

    fz_var(dst);
    fz_var(src);
    fz_var(map);
    fz_var(resources);
    fz_var(contents);
    fz_var(page_obj);
    fz_var(page_list);

    fz_try(ctx) {
        fz_register_document_handlers(ctx);
        dst = pdf_create_document(ctx);

        int body_pages = 0;
        int toc_count = 0;

        for (int i = 0; i < item_count; ++i) {
            src = pdf_open_document(ctx, items[i].path);
            int total = pdf_count_pages(ctx, src);
            int selected = parse_page_range(items[i].page_range, total, &page_list);
            if (selected > 0) {
                toc[toc_count].name = items[i].display_name ? items[i].display_name : items[i].path;
                toc[toc_count].body_offset = body_pages;
                toc_count++;

                map = pdf_new_graft_map(ctx, dst);
                for (int k = 0; k < selected; ++k) {
                    pdf_graft_mapped_page(ctx, map, -1, src, page_list[k]);
                    body_pages++;
                }
                pdf_drop_graft_map(ctx, map);
                map = NULL;
            }
            free(page_list);
            page_list = NULL;
            pdf_drop_document(ctx, src);
            src = NULL;
        }

        if (body_pages == 0) {
            fz_throw(ctx, FZ_ERROR_GENERIC, "No pages were selected to merge.");
        }

        if (generate_toc && toc_count > 0) {
            const int entries_per_page = 32;
            const int toc_pages = (toc_count + entries_per_page - 1) / entries_per_page;

            resources = pdf_new_dict(ctx, dst, 2);
            pdf_obj *fonts = pdf_new_dict(ctx, dst, 2);

            pdf_obj *f1 = pdf_new_dict(ctx, dst, 3);
            pdf_dict_puts_drop(ctx, f1, "Type", pdf_new_name(ctx, "Font"));
            pdf_dict_puts_drop(ctx, f1, "Subtype", pdf_new_name(ctx, "Type1"));
            pdf_dict_puts_drop(ctx, f1, "BaseFont", pdf_new_name(ctx, "Helvetica"));
            pdf_dict_puts_drop(ctx, fonts, "F1", f1);

            pdf_obj *f2 = pdf_new_dict(ctx, dst, 3);
            pdf_dict_puts_drop(ctx, f2, "Type", pdf_new_name(ctx, "Font"));
            pdf_dict_puts_drop(ctx, f2, "Subtype", pdf_new_name(ctx, "Type1"));
            pdf_dict_puts_drop(ctx, f2, "BaseFont", pdf_new_name(ctx, "Helvetica-Bold"));
            pdf_dict_puts_drop(ctx, fonts, "F2", f2);

            pdf_dict_puts_drop(ctx, resources, "Font", fonts);

            fz_rect a4 = { 0.0f, 0.0f, 595.0f, 842.0f };
            for (int tp = 0; tp < toc_pages; ++tp) {
                contents = fz_new_buffer(ctx, 4096);
                fz_append_string(ctx, contents, "BT\n");
                if (tp == 0) {
                    fz_append_string(ctx, contents, "/F2 18 Tf\n260 775 Td\n(Catalog) Tj\n");
                    fz_append_string(ctx, contents, "ET\n0.75 w 72 762 m 523 762 l S\nBT\n");
                } else {
                    fz_append_printf(ctx, contents, "/F2 12 Tf\n72 785 Td\n(Catalog - Page %d) Tj\n", tp + 1);
                }

                int start_idx = tp * entries_per_page;
                int end_idx = start_idx + entries_per_page;
                if (end_idx > toc_count) end_idx = toc_count;
                int y = (tp == 0) ? 735 : 755;

                for (int e = start_idx; e < end_idx; ++e) {
                    char safe_name[256];
                    escape_pdf_literal(toc[e].name, safe_name, sizeof(safe_name));
                    if (strlen(safe_name) > 58) {
                        strcpy(safe_name + 55, "...");
                    }
                    int actual_page = toc_pages + 1 + toc[e].body_offset;
                    fz_append_printf(
                        ctx, contents,
                        "1 0 0 1 72 %d Tm /F1 11 Tf (%d. %s) Tj\n"
                        "1 0 0 1 485 %d Tm /F2 11 Tf (%d) Tj\n",
                        y, e + 1, safe_name, y, actual_page
                    );
                    y -= 20;
                }

                fz_append_string(ctx, contents, "ET\n");
                page_obj = pdf_add_page(ctx, dst, a4, 0, resources, contents);
                pdf_insert_page(ctx, dst, tp, page_obj);
                pdf_drop_obj(ctx, page_obj);
                page_obj = NULL;
                fz_drop_buffer(ctx, contents);
                contents = NULL;
            }
        }

        pdf_write_options opts = pdf_default_write_options;
        opts.do_compress = 1;
        opts.do_garbage = 2;
        pdf_save_document(ctx, dst, output_utf8_path, &opts);
        success = 1;
    }
    fz_always(ctx) {
        free(page_list);
        if (map) pdf_drop_graft_map(ctx, map);
        if (src) pdf_drop_document(ctx, src);
        if (page_obj) pdf_drop_obj(ctx, page_obj);
        if (contents) fz_drop_buffer(ctx, contents);
        if (resources) pdf_drop_obj(ctx, resources);
        if (dst) pdf_drop_document(ctx, dst);
    }
    fz_catch(ctx) {
        write_err(err_buf, err_len, fz_caught_message(ctx));
        success = 0;
    }

    free(toc);
    fz_drop_context(ctx);
    return success;
}
