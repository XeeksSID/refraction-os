#ifndef SID_PDF_MERGER_H
#define SID_PDF_MERGER_H

#include <stddef.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct SidMergeItem {
    const char *path;
    const char *display_name;
    const char *page_range;
} SidMergeItem;

int sid_pdf_quick_page_count(const char *utf8_path);

int sid_pdf_merge(
    const SidMergeItem *items,
    int item_count,
    const char *output_utf8_path,
    int generate_toc,
    char *err_buf,
    size_t err_len
);

#ifdef __cplusplus
}
#endif

#endif /* SID_PDF_MERGER_H */
