#pragma once

#include <QAbstractScrollArea>
#include <QHash>
#include <QImage>
#include <QMetaType>
#include <QMutex>
#include <QPoint>
#include <QRectF>
#include <QSizeF>
#include <QString>
#include <QStringList>
#include <QThread>
#include <QVector>
#include <QWaitCondition>
#include <cstdint>
#include <list>
#include <unordered_map>
#include <vector>

struct SidPdfDoc;
class QTimer;
class SearchBar;

struct SearchMatch {
    int pageIndex = 0;
    QVector<QRectF> rects;
};

Q_DECLARE_METATYPE(SearchMatch)
Q_DECLARE_METATYPE(QVector<SearchMatch>)

class PdfRenderWorker : public QThread {
    Q_OBJECT
public:
    explicit PdfRenderWorker(QObject *parent = nullptr);
    ~PdfRenderWorker() override;

    void requestOpen(const QString &filePath, uint64_t docId);
    void requestPages(const QVector<int> &pages, float renderScale, int scaleKey, uint64_t docId);
    void stopWorker();

signals:
    void documentOpened(uint64_t docId, QString filePath, QVector<QSizeF> pageSizes, QString error);
    void pageRendered(uint64_t docId, int pageIndex, int scaleKey, QImage image);

protected:
    void run() override;

private:
    QMutex m_mutex;
    QWaitCondition m_cond;
    bool m_stop = false;
    bool m_hasPendingOpen = false;
    QString m_pendingPath;
    uint64_t m_pendingDocId = 0;
    QVector<int> m_pendingPages;
    float m_pendingScale = 1.0f;
    int m_pendingScaleKey = 100;
    uint64_t m_pendingRenderDocId = 0;
    SidPdfDoc *m_doc = nullptr;
    uint64_t m_activeDocId = 0;
};

class PdfSearchWorker : public QThread {
    Q_OBJECT
public:
    explicit PdfSearchWorker(QObject *parent = nullptr);
    ~PdfSearchWorker() override;

    void setDocument(const QString &filePath, uint64_t docId);
    void requestSearch(uint64_t docId, uint64_t searchSeq, const QString &query, bool caseSensitive);
    void cancelSearch();
    void stopWorker();

signals:
    void searchFinished(uint64_t docId, uint64_t searchSeq, QVector<SearchMatch> matches);

protected:
    void run() override;

private:
    QMutex m_mutex;
    QWaitCondition m_cond;
    bool m_stop = false;
    bool m_hasPendingDoc = false;
    QString m_pendingPath;
    uint64_t m_pendingDocId = 0;
    bool m_hasPendingSearch = false;
    uint64_t m_pendingSearchDocId = 0;
    uint64_t m_pendingSearchSeq = 0;
    QString m_pendingQuery;
    bool m_pendingCase = false;
    volatile int m_cancelFlag = 0;
    SidPdfDoc *m_doc = nullptr;
    uint64_t m_activeDocId = 0;
};

class PdfViewport : public QAbstractScrollArea {
    Q_OBJECT
public:
    explicit PdfViewport(QWidget *parent = nullptr);
    ~PdfViewport() override;

    void openPdf(const QString &filePath);
    void goToPage(int oneBasedPage);
    void zoomIn();
    void zoomOut();
    void fitToWidth();
    void openSearchBar();
    void closeSearchBar();
    bool isSearchBarVisible() const;
    void findNext();
    void findPrevious();
    void setLoupeEnabled(bool enabled);
    bool isLoupeEnabled() const { return m_loupeToggled; }
    void copySelection();
    void clearSelection();

    const QString &filePath() const { return m_currentFilePath; }
    QString documentTitle() const { return m_documentTitle; }
    const QVector<QSizeF> &pageSizes() const { return m_pageSizes; }
    int currentPage() const { return m_currentPage; }
    int pageCount() const { return static_cast<int>(m_pageSizes.size()); }

signals:
    void pageChanged(int currentPage, int totalPages);
    void documentLoaded(const QString &filePath, const QVector<QSizeF> &pageSizes);
    void documentTitleChanged(const QString &title);
    void openFailed(const QString &error);
    void loupeToggled(bool enabled);
    void openFilesRequested(const QStringList &filePaths);

protected:
    void paintEvent(QPaintEvent *event) override;
    void resizeEvent(QResizeEvent *event) override;
    void scrollContentsBy(int dx, int dy) override;
    void wheelEvent(QWheelEvent *event) override;
    void keyPressEvent(QKeyEvent *event) override;
    void keyReleaseEvent(QKeyEvent *event) override;
    void mousePressEvent(QMouseEvent *event) override;
    void mouseMoveEvent(QMouseEvent *event) override;
    void mouseReleaseEvent(QMouseEvent *event) override;
    void mouseDoubleClickEvent(QMouseEvent *event) override;
    void leaveEvent(QEvent *event) override;
    void contextMenuEvent(QContextMenuEvent *event) override;
    void dragEnterEvent(QDragEnterEvent *event) override;
    void dropEvent(QDropEvent *event) override;

private slots:
    void onDocumentOpened(uint64_t docId, const QString &filePath,
                          const QVector<QSizeF> &pageSizes, const QString &error);
    void onPageRendered(uint64_t docId, int pageIndex, int scaleKey, const QImage &image);
    void onSearchRequested(const QString &query, bool caseSensitive);
    void onSearchFinished(uint64_t docId, uint64_t searchSeq, const QVector<SearchMatch> &matches);
    void renderSharpLoupeTile();

private:
    struct CacheEntry {
        int pageIndex;
        int scaleKey;
        QImage image;
        size_t bytes;
    };

    struct CachedChar {
        uint32_t cp;
        QRectF rect;
        int lineId;
    };

    void recomputeLayout();
    void updateCurrentPage();
    void scheduleVisibleRenders();
    void setZoom(float newZoom);
    int currentScaleKey() const;
    void positionSearchBar();
    void clearSearchMatches();
    void scrollToMatch(int matchIdx);
    bool mapViewportToPdf(const QPoint &vpPos, int &outPageIndex, QPointF &outPdfPt) const;
    bool ensureHelperDoc();
    bool ensurePageTextLoaded(int pageIndex);
    int findNearestCharIndex(const QPointF &pdfPt) const;
    void updateSelectionGeometry();
    QString selectedTextString() const;
    bool isLoupeActive() const { return m_loupeToggled || m_zKeyHeld; }

    const QImage *findCachedPage(int pageIndex, int scaleKey);
    const QImage *findAnyScaleCachedPage(int pageIndex) const;
    void putCachedPage(int pageIndex, int scaleKey, const QImage &image);
    void clearCache();

    PdfRenderWorker *m_worker = nullptr;
    PdfSearchWorker *m_searchWorker = nullptr;
    SearchBar *m_searchBar = nullptr;
    QString m_currentFilePath;
    QString m_documentTitle;
    SidPdfDoc *m_helperDoc = nullptr;
    uint64_t m_docId = 0;
    uint64_t m_searchSeq = 0;

    QVector<QSizeF> m_pageSizes;
    std::vector<int> m_pageTopY;
    std::vector<int> m_pagePixelH;
    std::vector<int> m_pagePixelW;
    int m_totalHeight = 0;
    int m_maxWidth = 0;

    QVector<SearchMatch> m_searchMatches;
    QHash<int, QVector<int>> m_pageMatchIndices;
    int m_activeMatchIdx = -1;

    int m_textPageIndex = -1;
    QVector<CachedChar> m_pageChars;
    bool m_selecting = false;
    int m_selPageIndex = -1;
    int m_selAnchorChar = -1;
    int m_selCurrentChar = -1;
    QVector<QRectF> m_selRects;

    bool m_panning = false;
    QPoint m_panLastPos;

    bool m_loupeToggled = false;
    bool m_zKeyHeld = false;
    bool m_mouseInViewport = false;
    QPoint m_mousePos;
    QTimer *m_loupeTimer = nullptr;
    QImage m_loupeImage;
    int m_loupePageIndex = -1;
    QPointF m_loupePdfCenter;

    float m_zoom = 1.25f;
    bool m_fitWidthPending = false;
    int m_currentPage = 0;

    static constexpr int kPageGap = 14;
    static constexpr int kMargin = 20;
    static constexpr size_t kMaxCacheBytes = 96ULL * 1024ULL * 1024ULL;
    size_t m_cacheBytes = 0;
    std::list<CacheEntry> m_lruList;
    std::unordered_map<uint64_t, std::list<CacheEntry>::iterator> m_cacheMap;
};
