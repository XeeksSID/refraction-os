#include "PdfViewport.h"
#include "RefractionTheme.h"
#include "SearchBar.h"
#include "pdf_engine.h"

#include <QApplication>
#include <QClipboard>
#include <QContextMenuEvent>
#include <QDragEnterEvent>
#include <QDropEvent>
#include <QFileInfo>
#include <QKeyEvent>
#include <QMenu>
#include <QMimeData>
#include <QMouseEvent>
#include <QPainter>
#include <QPainterPath>
#include <QResizeEvent>
#include <QScrollBar>
#include <QTimer>
#include <QUrl>
#include <QWheelEvent>
#include <algorithm>
#include <cmath>
#include <limits>

static inline uint64_t makeCacheKey(int pageIndex, int scaleKey) {
    return (static_cast<uint64_t>(static_cast<uint32_t>(pageIndex)) << 32) |
           static_cast<uint32_t>(scaleKey);
}

static bool isWordChar(uint32_t cp) {
    if ((cp >= '0' && cp <= '9') || (cp >= 'A' && cp <= 'Z') ||
        (cp >= 'a' && cp <= 'z') || cp == '_') {
        return true;
    }
    return cp >= 0xC0;
}

/* ==================== Background Render Worker ==================== */
PdfRenderWorker::PdfRenderWorker(QObject *parent) : QThread(parent) {}

PdfRenderWorker::~PdfRenderWorker() {
    stopWorker();
}

void PdfRenderWorker::requestOpen(const QString &filePath, uint64_t docId) {
    QMutexLocker locker(&m_mutex);
    m_pendingPath = filePath;
    m_pendingDocId = docId;
    m_hasPendingOpen = true;
    m_pendingPages.clear();
    m_cond.wakeOne();
}

void PdfRenderWorker::requestPages(const QVector<int> &pages, float renderScale,
                                   int scaleKey, uint64_t docId) {
    QMutexLocker locker(&m_mutex);
    m_pendingPages = pages;
    m_pendingScale = renderScale;
    m_pendingScaleKey = scaleKey;
    m_pendingRenderDocId = docId;
    m_cond.wakeOne();
}

void PdfRenderWorker::stopWorker() {
    {
        QMutexLocker locker(&m_mutex);
        m_stop = true;
        m_cond.wakeOne();
    }
    wait();
}

void PdfRenderWorker::run() {
    while (true) {
        bool doOpen = false;
        QString pathToOpen;
        uint64_t openDocId = 0;
        int pageToRender = -1;
        float renderScale = 1.0f;
        int scaleKey = 100;
        uint64_t renderDocId = 0;

        {
            QMutexLocker locker(&m_mutex);
            while (!m_stop && !m_hasPendingOpen && m_pendingPages.isEmpty()) {
                m_cond.wait(&m_mutex);
            }
            if (m_stop) break;

            if (m_hasPendingOpen) {
                doOpen = true;
                pathToOpen = m_pendingPath;
                openDocId = m_pendingDocId;
                m_hasPendingOpen = false;
                m_pendingPages.clear();
            } else if (!m_pendingPages.isEmpty()) {
                pageToRender = m_pendingPages.takeFirst();
                renderScale = m_pendingScale;
                scaleKey = m_pendingScaleKey;
                renderDocId = m_pendingRenderDocId;
            }
        }

        if (doOpen) {
            if (m_doc) {
                sid_pdf_close(m_doc);
                m_doc = nullptr;
            }
            char errBuf[512] = {0};
            QByteArray utf8 = pathToOpen.toUtf8();
            m_doc = sid_pdf_open(utf8.constData(), errBuf, sizeof(errBuf));
            m_activeDocId = openDocId;
            if (!m_doc) {
                emit documentOpened(openDocId, pathToOpen, {}, QString::fromUtf8(errBuf));
            } else {
                int count = sid_pdf_page_count(m_doc);
                QVector<QSizeF> sizes;
                sizes.reserve(count);
                for (int i = 0; i < count; ++i) {
                    SidPageSize sz = sid_pdf_page_size(m_doc, i);
                    sizes.append(QSizeF(sz.width, sz.height));
                }
                emit documentOpened(openDocId, pathToOpen, sizes, QString());
            }
            continue;
        }

        if (pageToRender >= 0 && m_doc && renderDocId == m_activeDocId) {
            SidRenderedPage rendered;
            if (sid_pdf_render_page(m_doc, pageToRender, renderScale, &rendered)) {
                QImage img(
                    rendered.pixels,
                    rendered.width,
                    rendered.height,
                    rendered.stride,
                    QImage::Format_RGB888,
                    [](void *ptr) { sid_pdf_free_buffer(ptr); },
                    rendered.pixels
                );
                emit pageRendered(renderDocId, pageToRender, scaleKey, img);
            }
        }
    }

    if (m_doc) {
        sid_pdf_close(m_doc);
        m_doc = nullptr;
    }
}

/* ==================== Dedicated Background Search Worker ==================== */
PdfSearchWorker::PdfSearchWorker(QObject *parent) : QThread(parent) {}

PdfSearchWorker::~PdfSearchWorker() {
    stopWorker();
}

void PdfSearchWorker::setDocument(const QString &filePath, uint64_t docId) {
    QMutexLocker locker(&m_mutex);
    m_cancelFlag = 1;
    m_pendingPath = filePath;
    m_pendingDocId = docId;
    m_hasPendingDoc = true;
    m_hasPendingSearch = false;
    m_cond.wakeOne();
}

void PdfSearchWorker::requestSearch(uint64_t docId, uint64_t searchSeq,
                                    const QString &query, bool caseSensitive) {
    QMutexLocker locker(&m_mutex);
    m_cancelFlag = 1;
    m_pendingSearchDocId = docId;
    m_pendingSearchSeq = searchSeq;
    m_pendingQuery = query;
    m_pendingCase = caseSensitive;
    m_hasPendingSearch = true;
    m_cond.wakeOne();
}

void PdfSearchWorker::cancelSearch() {
    QMutexLocker locker(&m_mutex);
    m_cancelFlag = 1;
    m_hasPendingSearch = false;
}

void PdfSearchWorker::stopWorker() {
    {
        QMutexLocker locker(&m_mutex);
        m_cancelFlag = 1;
        m_stop = true;
        m_cond.wakeOne();
    }
    wait();
}

void PdfSearchWorker::run() {
    while (true) {
        bool doOpen = false;
        QString pathToOpen;
        uint64_t openDocId = 0;
        bool doSearch = false;
        uint64_t searchDocId = 0;
        uint64_t searchSeq = 0;
        QString query;
        bool caseSensitive = false;

        {
            QMutexLocker locker(&m_mutex);
            while (!m_stop && !m_hasPendingDoc && !m_hasPendingSearch) {
                m_cond.wait(&m_mutex);
            }
            if (m_stop) break;

            if (m_hasPendingDoc) {
                doOpen = true;
                pathToOpen = m_pendingPath;
                openDocId = m_pendingDocId;
                m_hasPendingDoc = false;
            } else if (m_hasPendingSearch) {
                doSearch = true;
                searchDocId = m_pendingSearchDocId;
                searchSeq = m_pendingSearchSeq;
                query = m_pendingQuery;
                caseSensitive = m_pendingCase;
                m_hasPendingSearch = false;
                m_cancelFlag = 0;
            }
        }

        if (doOpen) {
            if (m_doc) {
                sid_pdf_close(m_doc);
                m_doc = nullptr;
            }
            char errBuf[256] = {0};
            m_doc = sid_pdf_open_search_handle(pathToOpen.toUtf8().constData(), errBuf, sizeof(errBuf));
            m_activeDocId = openDocId;
            continue;
        }

        if (doSearch && m_doc && searchDocId == m_activeDocId) {
            SidSearchResult res;
            QByteArray utf8 = query.toUtf8();
            sid_pdf_search_document(
                m_doc,
                utf8.constData(),
                caseSensitive ? 1 : 0,
                5000,
                &m_cancelFlag,
                &res
            );
            if (!res.cancelled) {
                QVector<SearchMatch> matches;
                matches.reserve(res.hit_count);
                for (int i = 0; i < res.hit_count; ++i) {
                    const SidSearchHit &h = res.hits[i];
                    SearchMatch sm;
                    sm.pageIndex = h.page_index;
                    sm.rects.reserve(h.rect_count);
                    for (int r = 0; r < h.rect_count; ++r) {
                        const SidRect &sr = res.rects[h.rect_offset + r];
                        sm.rects.append(QRectF(sr.x0, sr.y0, sr.x1 - sr.x0, sr.y1 - sr.y0));
                    }
                    matches.append(std::move(sm));
                }
                emit searchFinished(searchDocId, searchSeq, matches);
            }
            sid_pdf_free_search_result(&res);
        }
    }

    if (m_doc) {
        sid_pdf_close(m_doc);
        m_doc = nullptr;
    }
}

/* ==================== Virtualized PDF Viewport ==================== */
PdfViewport::PdfViewport(QWidget *parent)
    : QAbstractScrollArea(parent) {
    qRegisterMetaType<SearchMatch>("SearchMatch");
    qRegisterMetaType<QVector<SearchMatch>>("QVector<SearchMatch>");

    setAcceptDrops(true);
    setFocusPolicy(Qt::StrongFocus);
    setFrameShape(QFrame::NoFrame);
    viewport()->setAutoFillBackground(false);
    viewport()->setMouseTracking(true);
    verticalScrollBar()->setSingleStep(48);
    horizontalScrollBar()->setSingleStep(48);

    m_worker = new PdfRenderWorker(this);
    connect(m_worker, &PdfRenderWorker::documentOpened,
            this, &PdfViewport::onDocumentOpened, Qt::QueuedConnection);
    connect(m_worker, &PdfRenderWorker::pageRendered,
            this, &PdfViewport::onPageRendered, Qt::QueuedConnection);
    m_worker->start();

    m_searchWorker = new PdfSearchWorker(this);
    connect(m_searchWorker, &PdfSearchWorker::searchFinished,
            this, &PdfViewport::onSearchFinished, Qt::QueuedConnection);
    m_searchWorker->start();

    m_searchBar = new SearchBar(viewport());
    connect(m_searchBar, &SearchBar::searchRequested, this, &PdfViewport::onSearchRequested);
    connect(m_searchBar, &SearchBar::nextRequested, this, &PdfViewport::findNext);
    connect(m_searchBar, &SearchBar::prevRequested, this, &PdfViewport::findPrevious);
    connect(m_searchBar, &SearchBar::closeRequested, this, &PdfViewport::closeSearchBar);

    m_loupeTimer = new QTimer(this);
    m_loupeTimer->setSingleShot(true);
    m_loupeTimer->setInterval(25);
    connect(m_loupeTimer, &QTimer::timeout, this, &PdfViewport::renderSharpLoupeTile);
}

PdfViewport::~PdfViewport() {
    if (m_searchWorker) m_searchWorker->stopWorker();
    if (m_worker) m_worker->stopWorker();
    if (m_helperDoc) {
        sid_pdf_close(m_helperDoc);
        m_helperDoc = nullptr;
    }
}

void PdfViewport::openPdf(const QString &filePath) {
    if (filePath.isEmpty()) return;
    ++m_docId;
    m_currentFilePath = filePath;
    m_documentTitle = QFileInfo(filePath).fileName();
    m_fitWidthPending = true;

    if (m_helperDoc) {
        sid_pdf_close(m_helperDoc);
        m_helperDoc = nullptr;
    }
    m_textPageIndex = -1;
    m_pageChars.clear();
    clearSelection();
    clearSearchMatches();
    m_loupeImage = QImage();

    m_searchWorker->setDocument(filePath, m_docId);
    m_worker->requestOpen(filePath, m_docId);
}

void PdfViewport::goToPage(int oneBasedPage) {
    const int n = static_cast<int>(m_pageTopY.size());
    if (n == 0) return;
    int idx = std::clamp(oneBasedPage - 1, 0, n - 1);
    int y = qMax(0, m_pageTopY[idx] - kMargin);
    verticalScrollBar()->setValue(qBound(0, y, verticalScrollBar()->maximum()));
}

void PdfViewport::onDocumentOpened(uint64_t docId, const QString &filePath,
                                   const QVector<QSizeF> &pageSizes, const QString &error) {
    if (docId != m_docId) return;
    if (!error.isEmpty()) {
        m_currentFilePath.clear();
        m_documentTitle.clear();
        emit openFailed(error);
        return;
    }

    clearCache();
    clearSelection();
    clearSearchMatches();
    m_pageSizes = pageSizes;
    m_documentTitle = QFileInfo(filePath).fileName();

    emit documentTitleChanged(m_documentTitle);
    emit documentLoaded(filePath, pageSizes);

    if (m_fitWidthPending && !m_pageSizes.isEmpty()) {
        m_fitWidthPending = false;
        fitToWidth();
    } else {
        recomputeLayout();
    }

    verticalScrollBar()->setValue(0);
    horizontalScrollBar()->setValue(0);
    updateCurrentPage();
    scheduleVisibleRenders();

    if (m_searchBar->isVisible() && !m_searchBar->queryText().trimmed().isEmpty()) {
        onSearchRequested(m_searchBar->queryText(), m_searchBar->caseSensitive());
    }
    viewport()->update();
}

void PdfViewport::onPageRendered(uint64_t docId, int pageIndex, int scaleKey, const QImage &image) {
    if (docId != m_docId) return;
    QImage copy = image;
    copy.setDevicePixelRatio(viewport()->devicePixelRatioF());
    putCachedPage(pageIndex, scaleKey, copy);
    viewport()->update();
}

bool PdfViewport::ensureHelperDoc() {
    if (m_helperDoc) return true;
    if (m_currentFilePath.isEmpty()) return false;
    char errBuf[256] = {0};
    m_helperDoc = sid_pdf_open_search_handle(m_currentFilePath.toUtf8().constData(), errBuf, sizeof(errBuf));
    return m_helperDoc != nullptr;
}

bool PdfViewport::ensurePageTextLoaded(int pageIndex) {
    if (m_textPageIndex == pageIndex) return !m_pageChars.isEmpty();
    m_textPageIndex = pageIndex;
    m_pageChars.clear();
    if (!ensureHelperDoc()) return false;

    SidPageText txt;
    if (!sid_pdf_extract_page_chars(m_helperDoc, pageIndex, &txt)) return false;
    m_pageChars.reserve(txt.count);
    for (int i = 0; i < txt.count; ++i) {
        const SidCharInfo &ci = txt.chars[i];
        m_pageChars.append({
            ci.cp,
            QRectF(ci.rect.x0, ci.rect.y0, ci.rect.x1 - ci.rect.x0, ci.rect.y1 - ci.rect.y0),
            ci.line_id
        });
    }
    sid_pdf_free_page_text(&txt);
    return !m_pageChars.isEmpty();
}

bool PdfViewport::mapViewportToPdf(const QPoint &vpPos, int &outPageIndex, QPointF &outPdfPt) const {
    const int n = static_cast<int>(m_pageSizes.size());
    if (n == 0) return false;

    int scrollY = verticalScrollBar()->value();
    int scrollX = horizontalScrollBar()->value();
    int viewW = viewport()->width();
    int docY = vpPos.y() + scrollY;

    auto it = std::upper_bound(m_pageTopY.begin(), m_pageTopY.end(), docY);
    int idx = static_cast<int>(it - m_pageTopY.begin()) - 1;
    if (idx < 0 || idx >= n) return false;

    int pw = m_pagePixelW[idx];
    int ph = m_pagePixelH[idx];
    int pageX = (pw < viewW) ? (viewW - pw) / 2 : (kMargin - scrollX);
    int pageY = m_pageTopY[idx] - scrollY;

    if (vpPos.x() < pageX || vpPos.x() > pageX + pw ||
        vpPos.y() < pageY || vpPos.y() > pageY + ph) {
        return false;
    }

    outPageIndex = idx;
    outPdfPt = QPointF((vpPos.x() - pageX) / m_zoom, (vpPos.y() - pageY) / m_zoom);
    return true;
}

int PdfViewport::findNearestCharIndex(const QPointF &pdfPt) const {
    if (m_pageChars.isEmpty()) return -1;
    int best = -1;
    double bestScore = std::numeric_limits<double>::max();
    for (int i = 0; i < m_pageChars.size(); ++i) {
        const QRectF &r = m_pageChars[i].rect;
        double dx = 0.0;
        if (pdfPt.x() < r.left()) dx = r.left() - pdfPt.x();
        else if (pdfPt.x() > r.right()) dx = pdfPt.x() - r.right();
        double dy = 0.0;
        if (pdfPt.y() < r.top()) dy = r.top() - pdfPt.y();
        else if (pdfPt.y() > r.bottom()) dy = pdfPt.y() - r.bottom();
        double score = dx * dx + (dy * 6.0) * (dy * 6.0);
        if (score < bestScore) {
            bestScore = score;
            best = i;
        }
    }
    return best;
}

void PdfViewport::updateSelectionGeometry() {
    m_selRects.clear();
    if (m_selPageIndex < 0 || m_selAnchorChar < 0 || m_selCurrentChar < 0 || m_pageChars.isEmpty()) {
        return;
    }
    int a = std::clamp(qMin(m_selAnchorChar, m_selCurrentChar), 0, static_cast<int>(m_pageChars.size()) - 1);
    int b = std::clamp(qMax(m_selAnchorChar, m_selCurrentChar), 0, static_cast<int>(m_pageChars.size()) - 1);
    int curLine = -999999;
    QRectF curRect;
    bool hasCur = false;

    for (int i = a; i <= b; ++i) {
        const CachedChar &ch = m_pageChars[i];
        if (!hasCur) {
            curRect = ch.rect;
            curLine = ch.lineId;
            hasCur = true;
        } else if (ch.lineId == curLine) {
            curRect = curRect.united(ch.rect);
        } else {
            m_selRects.append(curRect);
            curRect = ch.rect;
            curLine = ch.lineId;
        }
    }
    if (hasCur) m_selRects.append(curRect);
}

QString PdfViewport::selectedTextString() const {
    if (m_selPageIndex < 0 || m_selAnchorChar < 0 || m_selCurrentChar < 0 || m_pageChars.isEmpty()) {
        return {};
    }
    int a = std::clamp(qMin(m_selAnchorChar, m_selCurrentChar), 0, static_cast<int>(m_pageChars.size()) - 1);
    int b = std::clamp(qMax(m_selAnchorChar, m_selCurrentChar), 0, static_cast<int>(m_pageChars.size()) - 1);

    QString out;
    out.reserve(b - a + 16);
    int prevLine = m_pageChars[a].lineId;
    for (int i = a; i <= b; ++i) {
        const CachedChar &ch = m_pageChars[i];
        if (ch.lineId != prevLine) {
            out.append('\n');
            prevLine = ch.lineId;
        }
        char32_t u = static_cast<char32_t>(ch.cp);
        out.append(QString::fromUcs4(&u, 1));
    }
    return out;
}

void PdfViewport::copySelection() {
    QString text = selectedTextString();
    if (!text.isEmpty()) {
        QApplication::clipboard()->setText(text);
    }
}

void PdfViewport::clearSelection() {
    m_selecting = false;
    m_selPageIndex = -1;
    m_selAnchorChar = -1;
    m_selCurrentChar = -1;
    m_selRects.clear();
}

void PdfViewport::setLoupeEnabled(bool enabled) {
    if (m_loupeToggled == enabled) return;
    m_loupeToggled = enabled;
    m_loupeImage = QImage();
    if (isLoupeActive()) {
        viewport()->setCursor(Qt::CrossCursor);
        m_loupeTimer->start();
    } else {
        viewport()->unsetCursor();
    }
    emit loupeToggled(m_loupeToggled);
    viewport()->update();
}

void PdfViewport::renderSharpLoupeTile() {
    if (!isLoupeActive() || !m_mouseInViewport) return;
    int pageIdx = -1;
    QPointF pdfPt;
    if (!mapViewportToPdf(m_mousePos, pageIdx, pdfPt)) {
        m_loupeImage = QImage();
        viewport()->update();
        return;
    }
    if (!ensureHelperDoc()) return;

    const float loupeW = 280.0f;
    const float loupeH = 180.0f;
    const double dpr = viewport()->devicePixelRatioF();
    const float loupeScale = static_cast<float>(qBound(1.8, m_zoom * 2.35, 8.0) * dpr);
    int tileW = static_cast<int>(std::round(loupeW * dpr));
    int tileH = static_cast<int>(std::round(loupeH * dpr));
    int cx = static_cast<int>(std::round(pdfPt.x() * loupeScale));
    int cy = static_cast<int>(std::round(pdfPt.y() * loupeScale));

    SidRenderedPage tile;
    if (sid_pdf_render_region(m_helperDoc, pageIdx, loupeScale,
                              cx - tileW / 2, cy - tileH / 2, tileW, tileH, &tile)) {
        QImage img(
            tile.pixels, tile.width, tile.height, tile.stride,
            QImage::Format_RGB888,
            [](void *ptr) { sid_pdf_free_buffer(ptr); },
            tile.pixels
        );
        img.setDevicePixelRatio(dpr);
        m_loupeImage = img;
        m_loupePageIndex = pageIdx;
        m_loupePdfCenter = pdfPt;
        viewport()->update();
    }
}

void PdfViewport::openSearchBar() {
    positionSearchBar();
    m_searchBar->openAndFocus();
    if (!m_searchBar->queryText().trimmed().isEmpty() &&
        m_searchMatches.isEmpty() && !m_pageSizes.isEmpty()) {
        onSearchRequested(m_searchBar->queryText(), m_searchBar->caseSensitive());
    }
}

void PdfViewport::closeSearchBar() {
    m_searchWorker->cancelSearch();
    clearSearchMatches();
    m_searchBar->hide();
    setFocus();
    viewport()->update();
}

bool PdfViewport::isSearchBarVisible() const {
    return m_searchBar && m_searchBar->isVisible();
}

void PdfViewport::positionSearchBar() {
    if (!m_searchBar) return;
    int barW = qMin(390, qMax(260, viewport()->width() - 24));
    m_searchBar->setFixedWidth(barW);
    m_searchBar->move(viewport()->width() - barW - 14, 12);
}

void PdfViewport::clearSearchMatches() {
    m_searchMatches.clear();
    m_pageMatchIndices.clear();
    m_activeMatchIdx = -1;
    if (m_searchBar) m_searchBar->setMatchStatus(0, 0, false);
}

void PdfViewport::onSearchRequested(const QString &query, bool caseSensitive) {
    ++m_searchSeq;
    const QString trimmed = query.trimmed();
    if (trimmed.isEmpty() || m_pageSizes.isEmpty()) {
        m_searchWorker->cancelSearch();
        clearSearchMatches();
        m_searchBar->setMatchStatus(0, 0, !trimmed.isEmpty());
        viewport()->update();
        return;
    }
    m_searchBar->setSearching();
    m_searchWorker->requestSearch(m_docId, m_searchSeq, trimmed, caseSensitive);
}

void PdfViewport::onSearchFinished(uint64_t docId, uint64_t searchSeq,
                                   const QVector<SearchMatch> &matches) {
    if (docId != m_docId || searchSeq != m_searchSeq) return;
    m_searchMatches = matches;
    m_pageMatchIndices.clear();
    for (int i = 0; i < m_searchMatches.size(); ++i) {
        m_pageMatchIndices[m_searchMatches[i].pageIndex].append(i);
    }

    if (m_searchMatches.isEmpty()) {
        m_activeMatchIdx = -1;
        m_searchBar->setMatchStatus(0, 0, true);
        viewport()->update();
        return;
    }

    int curZeroBased = qMax(0, m_currentPage - 1);
    int bestIdx = 0;
    for (int i = 0; i < m_searchMatches.size(); ++i) {
        if (m_searchMatches[i].pageIndex >= curZeroBased) {
            bestIdx = i;
            break;
        }
    }
    m_activeMatchIdx = bestIdx;
    m_searchBar->setMatchStatus(m_activeMatchIdx + 1, m_searchMatches.size(), true);
    scrollToMatch(m_activeMatchIdx);
    viewport()->update();
}

void PdfViewport::findNext() {
    if (m_searchMatches.isEmpty()) return;
    m_activeMatchIdx = (m_activeMatchIdx + 1) % m_searchMatches.size();
    m_searchBar->setMatchStatus(m_activeMatchIdx + 1, m_searchMatches.size(), true);
    scrollToMatch(m_activeMatchIdx);
    viewport()->update();
}

void PdfViewport::findPrevious() {
    if (m_searchMatches.isEmpty()) return;
    m_activeMatchIdx = (m_activeMatchIdx - 1 + m_searchMatches.size()) % m_searchMatches.size();
    m_searchBar->setMatchStatus(m_activeMatchIdx + 1, m_searchMatches.size(), true);
    scrollToMatch(m_activeMatchIdx);
    viewport()->update();
}

void PdfViewport::scrollToMatch(int matchIdx) {
    if (matchIdx < 0 || matchIdx >= m_searchMatches.size()) return;
    const SearchMatch &m = m_searchMatches[matchIdx];
    if (m.pageIndex < 0 || m.pageIndex >= static_cast<int>(m_pageTopY.size()) || m.rects.isEmpty()) return;

    const QRectF &r = m.rects.first();
    int hitCenterY = m_pageTopY[m.pageIndex] + static_cast<int>(std::round(r.center().y() * m_zoom));
    int targetScrollY = hitCenterY - viewport()->height() / 2;
    verticalScrollBar()->setValue(qBound(0, targetScrollY, verticalScrollBar()->maximum()));

    int pw = m_pagePixelW[m.pageIndex];
    int viewW = viewport()->width();
    if (pw > viewW) {
        int hitCenterX = kMargin + static_cast<int>(std::round(r.center().x() * m_zoom));
        int targetScrollX = hitCenterX - viewW / 2;
        horizontalScrollBar()->setValue(qBound(0, targetScrollX, horizontalScrollBar()->maximum()));
    }
}

int PdfViewport::currentScaleKey() const {
    return static_cast<int>(std::round(m_zoom * viewport()->devicePixelRatioF() * 100.0));
}

void PdfViewport::fitToWidth() {
    if (m_pageSizes.isEmpty()) return;
    int availW = qMax(200, viewport()->width() - 2 * kMargin);
    float firstPageW = static_cast<float>(m_pageSizes[0].width());
    if (firstPageW > 1.0f) {
        setZoom(static_cast<float>(availW) / firstPageW);
    }
}

void PdfViewport::zoomIn() {
    setZoom(m_zoom * 1.15f);
}

void PdfViewport::zoomOut() {
    setZoom(m_zoom / 1.15f);
}

void PdfViewport::setZoom(float newZoom) {
    newZoom = std::clamp(newZoom, 0.25f, 5.0f);
    if (std::abs(newZoom - m_zoom) < 0.005f) return;

    double scrollRatio = 0.0;
    if (m_totalHeight > 0) {
        scrollRatio = static_cast<double>(verticalScrollBar()->value()) / m_totalHeight;
    }
    m_zoom = newZoom;
    m_loupeImage = QImage();
    recomputeLayout();
    verticalScrollBar()->setValue(static_cast<int>(scrollRatio * m_totalHeight));
    scheduleVisibleRenders();
    viewport()->update();
}

void PdfViewport::recomputeLayout() {
    const int n = static_cast<int>(m_pageSizes.size());
    m_pageTopY.resize(n);
    m_pagePixelW.resize(n);
    m_pagePixelH.resize(n);

    int y = kMargin;
    int maxW = 0;
    for (int i = 0; i < n; ++i) {
        int pw = qMax(1, static_cast<int>(std::round(m_pageSizes[i].width() * m_zoom)));
        int ph = qMax(1, static_cast<int>(std::round(m_pageSizes[i].height() * m_zoom)));
        m_pageTopY[i] = y;
        m_pagePixelW[i] = pw;
        m_pagePixelH[i] = ph;
        y += ph + kPageGap;
        if (pw > maxW) maxW = pw;
    }

    m_totalHeight = n > 0 ? (y - kPageGap + kMargin) : 0;
    m_maxWidth = maxW + 2 * kMargin;
    verticalScrollBar()->setPageStep(viewport()->height());
    verticalScrollBar()->setRange(0, qMax(0, m_totalHeight - viewport()->height()));
    horizontalScrollBar()->setPageStep(viewport()->width());
    horizontalScrollBar()->setRange(0, qMax(0, m_maxWidth - viewport()->width()));
}

void PdfViewport::updateCurrentPage() {
    const int n = static_cast<int>(m_pageSizes.size());
    if (n == 0) {
        m_currentPage = 0;
        emit pageChanged(0, 0);
        return;
    }
    int centerY = verticalScrollBar()->value() + viewport()->height() / 2;
    auto it = std::upper_bound(m_pageTopY.begin(), m_pageTopY.end(), centerY);
    int idx = static_cast<int>(it - m_pageTopY.begin()) - 1;
    idx = std::clamp(idx, 0, n - 1);
    int oneBased = idx + 1;
    if (oneBased != m_currentPage) {
        m_currentPage = oneBased;
        emit pageChanged(m_currentPage, n);
    }
}

void PdfViewport::scheduleVisibleRenders() {
    const int n = static_cast<int>(m_pageSizes.size());
    if (n == 0) return;

    int viewTop = verticalScrollBar()->value();
    int viewBottom = viewTop + viewport()->height();
    auto it = std::upper_bound(m_pageTopY.begin(), m_pageTopY.end(), viewTop);
    int first = qMax(0, static_cast<int>(it - m_pageTopY.begin()) - 1);
    int last = first;
    while (last + 1 < n && m_pageTopY[last + 1] <= viewBottom) {
        ++last;
    }

    int scaleKey = currentScaleKey();
    float renderScale = m_zoom * static_cast<float>(viewport()->devicePixelRatioF());
    QVector<int> needed;
    for (int i = first; i <= last; ++i) {
        if (!findCachedPage(i, scaleKey)) needed.append(i);
    }
    for (int offset : { 1, 2, -1 }) {
        int p = (offset > 0) ? (last + offset) : (first + offset);
        if (p >= 0 && p < n && !findCachedPage(p, scaleKey)) {
            needed.append(p);
        }
    }
    if (!needed.isEmpty()) {
        m_worker->requestPages(needed, renderScale, scaleKey, m_docId);
    }
}

void PdfViewport::paintEvent(QPaintEvent *) {
    const auto &theme = RefractionTheme::instance();
    QPainter p(viewport());
    p.fillRect(viewport()->rect(), theme.bg);

    const int n = static_cast<int>(m_pageSizes.size());
    if (n == 0) {
        p.setPen(theme.sub);
        QFont f("Inter", 12);
        p.setFont(f);
        p.drawText(
            viewport()->rect(), Qt::AlignCenter,
            "SidPDF\n\n"
            "Click Open (Ctrl+O) or drag and drop PDFs here\n"
            "Ctrl+T: New Tab · Ctrl+F: Search · Ctrl+B: Pages & Bookmarks · Hold Z: Hover Zoom"
        );
        return;
    }

    int scrollY = verticalScrollBar()->value();
    int scrollX = horizontalScrollBar()->value();
    int viewW = viewport()->width();
    int viewBottom = scrollY + viewport()->height();
    int scaleKey = currentScaleKey();

    auto it = std::upper_bound(m_pageTopY.begin(), m_pageTopY.end(), scrollY);
    int first = qMax(0, static_cast<int>(it - m_pageTopY.begin()) - 1);

    for (int i = first; i < n; ++i) {
        int pageTop = m_pageTopY[i];
        if (pageTop > viewBottom) break;

        int pw = m_pagePixelW[i];
        int ph = m_pagePixelH[i];
        int x = (pw < viewW) ? (viewW - pw) / 2 : (kMargin - scrollX);
        int y = pageTop - scrollY;
        QRect target(x, y, pw, ph);

        p.fillRect(target.translated(2, 3), QColor(0, 0, 0, theme.isLight ? 38 : 90));

        if (const QImage *img = findCachedPage(i, scaleKey)) {
            p.drawImage(target, *img);
        } else if (const QImage *fallback = findAnyScaleCachedPage(i)) {
            p.setRenderHint(QPainter::SmoothPixmapTransform, true);
            p.drawImage(target, *fallback);
        } else {
            p.fillRect(target, Qt::white);
            p.setPen(QColor(150, 150, 155));
            p.drawText(target, Qt::AlignCenter, QString("Rendering page %1...").arg(i + 1));
        }

        auto matchIt = m_pageMatchIndices.constFind(i);
        if (matchIt != m_pageMatchIndices.constEnd()) {
            for (int matchIdx : matchIt.value()) {
                bool isActive = (matchIdx == m_activeMatchIdx);
                QColor fill = isActive ? QColor(255, 130, 0, 145) : QColor(255, 230, 0, 105);
                QPen border = isActive ? QPen(QColor(255, 85, 0, 235), 1.8)
                                       : QPen(QColor(220, 175, 0, 150), 1.0);
                p.setBrush(fill);
                p.setPen(border);
                for (const QRectF &r : m_searchMatches[matchIdx].rects) {
                    QRectF hr(
                        x + r.left() * m_zoom - 1.5,
                        y + r.top() * m_zoom - 1.0,
                        r.width() * m_zoom + 3.0,
                        r.height() * m_zoom + 2.0
                    );
                    p.drawRoundedRect(hr, 2.0, 2.0);
                }
            }
        }

        if (i == m_selPageIndex && !m_selRects.isEmpty()) {
            QColor selCol = theme.accent;
            selCol.setAlpha(96);
            p.setBrush(selCol);
            p.setPen(Qt::NoPen);
            for (const QRectF &r : m_selRects) {
                QRectF sr(
                    x + r.left() * m_zoom,
                    y + r.top() * m_zoom,
                    r.width() * m_zoom,
                    r.height() * m_zoom
                );
                p.drawRect(sr);
            }
        }
    }

    if (isLoupeActive() && m_mouseInViewport) {
        int hoverPage = -1;
        QPointF pdfPt;
        if (mapViewportToPdf(m_mousePos, hoverPage, pdfPt)) {
            const int loupeW = 280;
            const int loupeH = 180;
            int lx = m_mousePos.x() - loupeW / 2;
            int ly = m_mousePos.y() - loupeH - 22;
            if (ly < 10) ly = m_mousePos.y() + 24;
            lx = qBound(10, lx, qMax(10, viewport()->width() - loupeW - 10));
            ly = qBound(10, ly, qMax(10, viewport()->height() - loupeH - 10));

            QRect loupeRect(lx, ly, loupeW, loupeH);
            p.save();
            p.setRenderHint(QPainter::Antialiasing, true);
            p.setBrush(QColor(0, 0, 0, 110));
            p.setPen(Qt::NoPen);
            p.drawRoundedRect(loupeRect.translated(3, 4), 10, 10);

            QPainterPath clipPath;
            clipPath.addRoundedRect(loupeRect, 10, 10);
            p.setClipPath(clipPath);
            p.fillRect(loupeRect, Qt::white);

            bool drewSharp = (!m_loupeImage.isNull() &&
                              m_loupePageIndex == hoverPage &&
                              (m_loupePdfCenter - pdfPt).manhattanLength() < 4.0);
            if (drewSharp) {
                p.drawImage(loupeRect, m_loupeImage);
            } else if (const QImage *pageImg = findCachedPage(hoverPage, scaleKey)) {
                double dpr = pageImg->devicePixelRatioF();
                double imgScale = m_zoom * dpr;
                double srcW = (loupeW / 2.35) * dpr;
                double srcH = (loupeH / 2.35) * dpr;
                QRectF srcRect(
                    pdfPt.x() * imgScale - srcW / 2.0,
                    pdfPt.y() * imgScale - srcH / 2.0,
                    srcW,
                    srcH
                );
                p.setRenderHint(QPainter::SmoothPixmapTransform, true);
                p.drawImage(loupeRect, *pageImg, srcRect);
            }

            QColor crossCol = theme.accent;
            crossCol.setAlpha(140);
            p.setPen(QPen(crossCol, 1.0));
            QPoint c = loupeRect.center();
            p.drawLine(c.x() - 7, c.y(), c.x() + 7, c.y());
            p.drawLine(c.x(), c.y() - 7, c.x(), c.y() + 7);

            p.setClipping(false);
            p.setPen(QPen(theme.accent, 2.0));
            p.setBrush(Qt::NoBrush);
            p.drawRoundedRect(loupeRect, 10, 10);
            p.restore();
        }
    }
}

void PdfViewport::resizeEvent(QResizeEvent *event) {
    QAbstractScrollArea::resizeEvent(event);
    recomputeLayout();
    positionSearchBar();
    scheduleVisibleRenders();
}

void PdfViewport::scrollContentsBy(int dx, int dy) {
    Q_UNUSED(dx);
    Q_UNUSED(dy);
    updateCurrentPage();
    scheduleVisibleRenders();
    if (isLoupeActive()) m_loupeTimer->start();
    viewport()->update();
}

void PdfViewport::wheelEvent(QWheelEvent *event) {
    if (event->modifiers() & Qt::ControlModifier) {
        int delta = event->angleDelta().y();
        if (delta > 0) zoomIn();
        else if (delta < 0) zoomOut();
        event->accept();
        return;
    }
    QAbstractScrollArea::wheelEvent(event);
}

void PdfViewport::keyPressEvent(QKeyEvent *event) {
    if (event->key() == Qt::Key_Z && !event->isAutoRepeat() && !(event->modifiers() & Qt::ControlModifier)) {
        m_zKeyHeld = true;
        viewport()->setCursor(Qt::CrossCursor);
        m_loupeTimer->start();
        viewport()->update();
        return;
    }
    if ((event->modifiers() & Qt::ControlModifier) && event->key() == Qt::Key_C) {
        copySelection();
        return;
    }
    if (event->key() == Qt::Key_PageDown || event->key() == Qt::Key_Space) {
        verticalScrollBar()->setValue(verticalScrollBar()->value() + viewport()->height() - 40);
        return;
    }
    if (event->key() == Qt::Key_PageUp) {
        verticalScrollBar()->setValue(verticalScrollBar()->value() - viewport()->height() + 40);
        return;
    }
    if (event->modifiers() & Qt::ControlModifier) {
        if (event->key() == Qt::Key_Plus || event->key() == Qt::Key_Equal) { zoomIn(); return; }
        if (event->key() == Qt::Key_Minus) { zoomOut(); return; }
        if (event->key() == Qt::Key_0) { fitToWidth(); return; }
    }
    QAbstractScrollArea::keyPressEvent(event);
}

void PdfViewport::keyReleaseEvent(QKeyEvent *event) {
    if (event->key() == Qt::Key_Z && !event->isAutoRepeat()) {
        m_zKeyHeld = false;
        if (!m_loupeToggled) {
            viewport()->unsetCursor();
            m_loupeImage = QImage();
        }
        viewport()->update();
        return;
    }
    QAbstractScrollArea::keyReleaseEvent(event);
}

void PdfViewport::mousePressEvent(QMouseEvent *event) {
    setFocus();
    if (event->button() == Qt::MiddleButton) {
        m_panning = true;
        m_panLastPos = event->position().toPoint();
        viewport()->setCursor(Qt::ClosedHandCursor);
        event->accept();
        return;
    }
    if (event->button() == Qt::LeftButton && !isLoupeActive()) {
        int pageIdx = -1;
        QPointF pdfPt;
        if (mapViewportToPdf(event->position().toPoint(), pageIdx, pdfPt) && ensurePageTextLoaded(pageIdx)) {
            int chIdx = findNearestCharIndex(pdfPt);
            if (chIdx >= 0) {
                m_selecting = true;
                m_selPageIndex = pageIdx;
                m_selAnchorChar = chIdx;
                m_selCurrentChar = chIdx;
                m_selRects.clear();
                viewport()->update();
                event->accept();
                return;
            }
        }
        clearSelection();
        viewport()->update();
    }
    QAbstractScrollArea::mousePressEvent(event);
}

void PdfViewport::mouseMoveEvent(QMouseEvent *event) {
    m_mouseInViewport = true;
    m_mousePos = event->position().toPoint();
    if (m_panning) {
        QPoint delta = m_mousePos - m_panLastPos;
        m_panLastPos = m_mousePos;
        horizontalScrollBar()->setValue(horizontalScrollBar()->value() - delta.x());
        verticalScrollBar()->setValue(verticalScrollBar()->value() - delta.y());
        event->accept();
        return;
    }
    if (isLoupeActive()) {
        m_loupeTimer->start();
        viewport()->update();
        return;
    }
    if (m_selecting && m_selPageIndex >= 0) {
        int pageIdx = -1;
        QPointF pdfPt;
        if (mapViewportToPdf(m_mousePos, pageIdx, pdfPt) && pageIdx == m_selPageIndex) {
            int chIdx = findNearestCharIndex(pdfPt);
            if (chIdx >= 0 && chIdx != m_selCurrentChar) {
                m_selCurrentChar = chIdx;
                updateSelectionGeometry();
                viewport()->update();
            }
        }
        event->accept();
        return;
    }
    QAbstractScrollArea::mouseMoveEvent(event);
}

void PdfViewport::mouseReleaseEvent(QMouseEvent *event) {
    if (event->button() == Qt::MiddleButton && m_panning) {
        m_panning = false;
        viewport()->unsetCursor();
        event->accept();
        return;
    }
    if (event->button() == Qt::LeftButton && m_selecting) {
        m_selecting = false;
        if (m_selAnchorChar == m_selCurrentChar) {
            m_selRects.clear();
            viewport()->update();
        }
        event->accept();
        return;
    }
    QAbstractScrollArea::mouseReleaseEvent(event);
}

void PdfViewport::mouseDoubleClickEvent(QMouseEvent *event) {
    if (event->button() == Qt::LeftButton && !isLoupeActive()) {
        int pageIdx = -1;
        QPointF pdfPt;
        if (mapViewportToPdf(event->position().toPoint(), pageIdx, pdfPt) && ensurePageTextLoaded(pageIdx)) {
            int chIdx = findNearestCharIndex(pdfPt);
            if (chIdx >= 0) {
                int line = m_pageChars[chIdx].lineId;
                int left = chIdx;
                int right = chIdx;
                while (left > 0 && m_pageChars[left - 1].lineId == line &&
                       isWordChar(m_pageChars[left - 1].cp)) {
                    --left;
                }
                while (right + 1 < m_pageChars.size() && m_pageChars[right + 1].lineId == line &&
                       isWordChar(m_pageChars[right + 1].cp)) {
                    ++right;
                }
                m_selPageIndex = pageIdx;
                m_selAnchorChar = left;
                m_selCurrentChar = right;
                updateSelectionGeometry();
                viewport()->update();
                event->accept();
                return;
            }
        }
    }
    QAbstractScrollArea::mouseDoubleClickEvent(event);
}

void PdfViewport::leaveEvent(QEvent *event) {
    m_mouseInViewport = false;
    if (isLoupeActive()) {
        viewport()->update();
    }
    QAbstractScrollArea::leaveEvent(event);
}

void PdfViewport::contextMenuEvent(QContextMenuEvent *event) {
    QMenu menu(this);
    QAction *copyAct = menu.addAction("Copy Selected Text\tCtrl+C");
    copyAct->setEnabled(!m_selRects.isEmpty());
    connect(copyAct, &QAction::triggered, this, &PdfViewport::copySelection);
    menu.addSeparator();
    QAction *loupeAct = menu.addAction(m_loupeToggled ? "Disable Hover Zoom (Z)" : "Enable Hover Zoom (Z)");
    connect(loupeAct, &QAction::triggered, this, [this]() { setLoupeEnabled(!m_loupeToggled); });
    QAction *fitAct = menu.addAction("Fit to Width\tCtrl+0");
    connect(fitAct, &QAction::triggered, this, &PdfViewport::fitToWidth);
    QAction *findAct = menu.addAction("Find in PDF\tCtrl+F");
    connect(findAct, &QAction::triggered, this, &PdfViewport::openSearchBar);
    menu.exec(event->globalPos());
}

void PdfViewport::dragEnterEvent(QDragEnterEvent *event) {
    if (event->mimeData()->hasUrls()) {
        for (const QUrl &u : event->mimeData()->urls()) {
            if (u.toLocalFile().endsWith(".pdf", Qt::CaseInsensitive)) {
                event->acceptProposedAction();
                return;
            }
        }
    }
}

void PdfViewport::dropEvent(QDropEvent *event) {
    QStringList pdfs;
    for (const QUrl &u : event->mimeData()->urls()) {
        QString local = u.toLocalFile();
        if (local.endsWith(".pdf", Qt::CaseInsensitive)) {
            pdfs.append(local);
        }
    }
    if (pdfs.isEmpty()) return;
    if (m_currentFilePath.isEmpty() && pdfs.size() == 1) {
        openPdf(pdfs.first());
    } else {
        emit openFilesRequested(pdfs);
    }
}

const QImage *PdfViewport::findCachedPage(int pageIndex, int scaleKey) {
    uint64_t key = makeCacheKey(pageIndex, scaleKey);
    auto it = m_cacheMap.find(key);
    if (it == m_cacheMap.end()) return nullptr;
    m_lruList.splice(m_lruList.begin(), m_lruList, it->second);
    return &it->second->image;
}

const QImage *PdfViewport::findAnyScaleCachedPage(int pageIndex) const {
    for (const auto &entry : m_lruList) {
        if (entry.pageIndex == pageIndex) return &entry.image;
    }
    return nullptr;
}

void PdfViewport::putCachedPage(int pageIndex, int scaleKey, const QImage &image) {
    uint64_t key = makeCacheKey(pageIndex, scaleKey);
    size_t imgBytes = static_cast<size_t>(image.sizeInBytes());
    auto existing = m_cacheMap.find(key);
    if (existing != m_cacheMap.end()) {
        m_cacheBytes -= existing->second->bytes;
        m_lruList.erase(existing->second);
        m_cacheMap.erase(existing);
    }
    m_lruList.push_front({ pageIndex, scaleKey, image, imgBytes });
    m_cacheMap[key] = m_lruList.begin();
    m_cacheBytes += imgBytes;

    while (m_cacheBytes > kMaxCacheBytes && m_lruList.size() > 1) {
        const auto &oldest = m_lruList.back();
        m_cacheBytes -= oldest.bytes;
        m_cacheMap.erase(makeCacheKey(oldest.pageIndex, oldest.scaleKey));
        m_lruList.pop_back();
    }
}

void PdfViewport::clearCache() {
    m_cacheMap.clear();
    m_lruList.clear();
    m_cacheBytes = 0;
}
