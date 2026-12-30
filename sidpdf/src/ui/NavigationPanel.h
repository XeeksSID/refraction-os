#pragma once

#include <QAbstractListModel>
#include <QImage>
#include <QMetaType>
#include <QMutex>
#include <QPixmap>
#include <QSet>
#include <QSizeF>
#include <QString>
#include <QThread>
#include <QVector>
#include <QWaitCondition>
#include <QWidget>
#include <cstdint>
#include <list>
#include <unordered_map>

struct SidPdfDoc;
class QListView;
class QTabWidget;
class QTreeWidget;
class QTreeWidgetItem;

struct OutlineItem {
    QString title;
    int pageIndex = -1;
    int level = 0;
};

Q_DECLARE_METATYPE(OutlineItem)
Q_DECLARE_METATYPE(QVector<OutlineItem>)

class ThumbnailWorker : public QThread {
    Q_OBJECT
public:
    explicit ThumbnailWorker(QObject *parent = nullptr);
    ~ThumbnailWorker() override;

    void setDocument(const QString &filePath, uint64_t docId);
    void requestThumbnail(uint64_t docId, int pageIndex, float scale);
    void stopWorker();

signals:
    void outlineLoaded(uint64_t docId, QVector<OutlineItem> items);
    void thumbnailReady(uint64_t docId, int pageIndex, QImage image);

protected:
    void run() override;

private:
    struct ThumbReq {
        uint64_t docId;
        int pageIndex;
        float scale;
    };

    QMutex m_mutex;
    QWaitCondition m_cond;
    bool m_stop = false;
    bool m_hasPendingDoc = false;
    QString m_pendingPath;
    uint64_t m_pendingDocId = 0;
    QVector<ThumbReq> m_queue;
    SidPdfDoc *m_doc = nullptr;
    uint64_t m_activeDocId = 0;
};

class ThumbnailModel : public QAbstractListModel {
    Q_OBJECT
public:
    explicit ThumbnailModel(ThumbnailWorker *worker, QObject *parent = nullptr);

    void setDocument(uint64_t docId, const QVector<QSizeF> &pageSizes);
    void onThumbnailReady(uint64_t docId, int pageIndex, const QImage &image);

    int rowCount(const QModelIndex &parent = QModelIndex()) const override;
    QVariant data(const QModelIndex &index, int role = Qt::DisplayRole) const override;

private:
    static constexpr int kThumbTargetWidth = 128;
    static constexpr int kMaxCachedThumbs = 90;

    ThumbnailWorker *m_worker = nullptr;
    uint64_t m_docId = 0;
    QVector<QSizeF> m_pageSizes;
    mutable QSet<int> m_inFlight;
    mutable std::list<std::pair<int, QPixmap>> m_lru;
    mutable std::unordered_map<int, std::list<std::pair<int, QPixmap>>::iterator> m_cache;
    QPixmap m_placeholder;
};

class NavigationPanel : public QWidget {
    Q_OBJECT
public:
    explicit NavigationPanel(QWidget *parent = nullptr);
    ~NavigationPanel() override;

    void setDocument(const QString &filePath, const QVector<QSizeF> &pageSizes);
    void clearDocument();
    void setCurrentPage(int oneBasedPage);

signals:
    void pageSelected(int oneBasedPage);

private slots:
    void onOutlineLoaded(uint64_t docId, const QVector<OutlineItem> &items);
    void onThumbClicked(const QModelIndex &index);
    void onBookmarkActivated(QTreeWidgetItem *item, int column);

private:
    uint64_t m_docId = 0;
    QString m_currentPath;
    ThumbnailWorker *m_worker = nullptr;
    ThumbnailModel *m_thumbModel = nullptr;
    QTabWidget *m_tabs = nullptr;
    QListView *m_thumbView = nullptr;
    QTreeWidget *m_bookmarkTree = nullptr;
};
