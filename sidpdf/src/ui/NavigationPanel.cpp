#include "NavigationPanel.h"
#include "RefractionTheme.h"
#include "pdf_engine.h"

#include <QListView>
#include <QPainter>
#include <QTabWidget>
#include <QTreeWidget>
#include <QVBoxLayout>

ThumbnailWorker::ThumbnailWorker(QObject *parent) : QThread(parent) {}

ThumbnailWorker::~ThumbnailWorker() {
    stopWorker();
}

void ThumbnailWorker::setDocument(const QString &filePath, uint64_t docId) {
    QMutexLocker locker(&m_mutex);
    m_pendingPath = filePath;
    m_pendingDocId = docId;
    m_hasPendingDoc = true;
    m_queue.clear();
    m_cond.wakeOne();
}

void ThumbnailWorker::requestThumbnail(uint64_t docId, int pageIndex, float scale) {
    QMutexLocker locker(&m_mutex);
    if (m_queue.size() > 24) {
        m_queue.removeFirst();
    }
    m_queue.append({ docId, pageIndex, scale });
    m_cond.wakeOne();
}

void ThumbnailWorker::stopWorker() {
    {
        QMutexLocker locker(&m_mutex);
        m_stop = true;
        m_cond.wakeOne();
    }
    wait();
}

void ThumbnailWorker::run() {
    while (true) {
        bool doOpen = false;
        QString path;
        uint64_t openDocId = 0;
        bool doThumb = false;
        ThumbReq req{0, -1, 0.2f};

        {
            QMutexLocker locker(&m_mutex);
            while (!m_stop && !m_hasPendingDoc && m_queue.isEmpty()) {
                m_cond.wait(&m_mutex);
            }
            if (m_stop) break;

            if (m_hasPendingDoc) {
                doOpen = true;
                path = m_pendingPath;
                openDocId = m_pendingDocId;
                m_hasPendingDoc = false;
                m_queue.clear();
            } else if (!m_queue.isEmpty()) {
                doThumb = true;
                req = m_queue.takeLast();
            }
        }

        if (doOpen) {
            if (m_doc) {
                sid_pdf_close(m_doc);
                m_doc = nullptr;
            }
            m_activeDocId = openDocId;
            QVector<OutlineItem> items;
            if (!path.isEmpty()) {
                char errBuf[256] = {0};
                m_doc = sid_pdf_open_search_handle(path.toUtf8().constData(), errBuf, sizeof(errBuf));
                if (m_doc) {
                    SidOutlineList list;
                    if (sid_pdf_get_outline(m_doc, &list)) {
                        items.reserve(list.count);
                        for (int i = 0; i < list.count; ++i) {
                            items.append({
                                QString::fromUtf8(list.entries[i].title),
                                list.entries[i].page_index,
                                list.entries[i].level
                            });
                        }
                        sid_pdf_free_outline(&list);
                    }
                }
            }
            emit outlineLoaded(openDocId, items);
            continue;
        }

        if (doThumb && m_doc && req.docId == m_activeDocId) {
            SidRenderedPage rendered;
            if (sid_pdf_render_page(m_doc, req.pageIndex, req.scale, &rendered)) {
                QImage img(
                    rendered.pixels,
                    rendered.width,
                    rendered.height,
                    rendered.stride,
                    QImage::Format_RGB888,
                    [](void *ptr) { sid_pdf_free_buffer(ptr); },
                    rendered.pixels
                );
                emit thumbnailReady(req.docId, req.pageIndex, img);
            }
        }
    }

    if (m_doc) {
        sid_pdf_close(m_doc);
        m_doc = nullptr;
    }
}

ThumbnailModel::ThumbnailModel(ThumbnailWorker *worker, QObject *parent)
    : QAbstractListModel(parent), m_worker(worker) {
    m_placeholder = QPixmap(kThumbTargetWidth, 168);
    m_placeholder.fill(QColor(242, 242, 245));
    QPainter p(&m_placeholder);
    p.setPen(QColor(185, 185, 190));
    p.drawRect(0, 0, m_placeholder.width() - 1, m_placeholder.height() - 1);
}

void ThumbnailModel::setDocument(uint64_t docId, const QVector<QSizeF> &pageSizes) {
    beginResetModel();
    m_docId = docId;
    m_pageSizes = pageSizes;
    m_inFlight.clear();
    m_cache.clear();
    m_lru.clear();
    endResetModel();
}

int ThumbnailModel::rowCount(const QModelIndex &parent) const {
    return parent.isValid() ? 0 : m_pageSizes.size();
}

QVariant ThumbnailModel::data(const QModelIndex &index, int role) const {
    if (!index.isValid() || index.row() < 0 || index.row() >= m_pageSizes.size()) {
        return {};
    }
    int pageIdx = index.row();
    if (role == Qt::DisplayRole) {
        return QString::number(pageIdx + 1);
    }
    if (role == Qt::DecorationRole) {
        auto it = m_cache.find(pageIdx);
        if (it != m_cache.end()) {
            m_lru.splice(m_lru.begin(), m_lru, it->second);
            return it->second->second;
        }
        if (!m_inFlight.contains(pageIdx)) {
            m_inFlight.insert(pageIdx);
            float pw = static_cast<float>(qMax(1.0, m_pageSizes[pageIdx].width()));
            float scale = static_cast<float>(kThumbTargetWidth) / pw;
            scale = qBound(0.05f, scale, 0.45f);
            m_worker->requestThumbnail(m_docId, pageIdx, scale);
        }
        return m_placeholder;
    }
    return {};
}

void ThumbnailModel::onThumbnailReady(uint64_t docId, int pageIndex, const QImage &image) {
    if (docId != m_docId || pageIndex < 0 || pageIndex >= m_pageSizes.size()) return;
    m_inFlight.remove(pageIndex);

    QPixmap pm = QPixmap::fromImage(image);
    if (pm.width() > kThumbTargetWidth || pm.height() > 176) {
        pm = pm.scaled(kThumbTargetWidth, 176, Qt::KeepAspectRatio, Qt::SmoothTransformation);
    }

    auto existing = m_cache.find(pageIndex);
    if (existing != m_cache.end()) {
        m_lru.erase(existing->second);
        m_cache.erase(existing);
    }
    m_lru.emplace_front(pageIndex, pm);
    m_cache[pageIndex] = m_lru.begin();

    while (static_cast<int>(m_lru.size()) > kMaxCachedThumbs) {
        m_cache.erase(m_lru.back().first);
        m_lru.pop_back();
    }

    QModelIndex idx = index(pageIndex, 0);
    emit dataChanged(idx, idx, { Qt::DecorationRole });
}

NavigationPanel::NavigationPanel(QWidget *parent)
    : QWidget(parent) {
    qRegisterMetaType<OutlineItem>("OutlineItem");
    qRegisterMetaType<QVector<OutlineItem>>("QVector<OutlineItem>");

    setObjectName("NavigationPanel");
    setAttribute(Qt::WA_StyledBackground, true);
    setMinimumWidth(185);
    setMaximumWidth(340);

    m_worker = new ThumbnailWorker(this);
    m_thumbModel = new ThumbnailModel(m_worker, this);

    connect(m_worker, &ThumbnailWorker::outlineLoaded,
            this, &NavigationPanel::onOutlineLoaded, Qt::QueuedConnection);
    connect(m_worker, &ThumbnailWorker::thumbnailReady,
            m_thumbModel, &ThumbnailModel::onThumbnailReady, Qt::QueuedConnection);
    m_worker->start();

    auto *layout = new QVBoxLayout(this);
    layout->setContentsMargins(0, 0, 0, 0);
    layout->setSpacing(0);

    m_tabs = new QTabWidget(this);
    m_tabs->setDocumentMode(true);

    m_thumbView = new QListView(m_tabs);
    m_thumbView->setModel(m_thumbModel);
    m_thumbView->setViewMode(QListView::IconMode);
    m_thumbView->setFlow(QListView::TopToBottom);
    m_thumbView->setWrapping(false);
    m_thumbView->setUniformItemSizes(true);
    m_thumbView->setResizeMode(QListView::Adjust);
    m_thumbView->setIconSize(QSize(128, 176));
    m_thumbView->setGridSize(QSize(156, 206));
    m_thumbView->setSpacing(6);
    m_thumbView->setMovement(QListView::Static);
    m_thumbView->setVerticalScrollMode(QAbstractItemView::ScrollPerPixel);
    m_thumbView->setHorizontalScrollBarPolicy(Qt::ScrollBarAlwaysOff);
    connect(m_thumbView, &QListView::clicked, this, &NavigationPanel::onThumbClicked);
    m_tabs->addTab(m_thumbView, "Pages");

    m_bookmarkTree = new QTreeWidget(m_tabs);
    m_bookmarkTree->setHeaderHidden(true);
    m_bookmarkTree->setIndentation(14);
    m_bookmarkTree->setAnimated(true);
    m_bookmarkTree->setExpandsOnDoubleClick(false);
    connect(m_bookmarkTree, &QTreeWidget::itemClicked, this, &NavigationPanel::onBookmarkActivated);
    m_tabs->addTab(m_bookmarkTree, "Bookmarks");

    layout->addWidget(m_tabs);
}

NavigationPanel::~NavigationPanel() {
    if (m_worker) m_worker->stopWorker();
}

void NavigationPanel::clearDocument() {
    ++m_docId;
    m_currentPath.clear();
    m_thumbModel->setDocument(m_docId, {});
    m_bookmarkTree->clear();
    m_worker->setDocument(QString(), m_docId);
}

void NavigationPanel::setDocument(const QString &filePath, const QVector<QSizeF> &pageSizes) {
    if (filePath.isEmpty() || pageSizes.isEmpty()) {
        clearDocument();
        return;
    }
    if (m_currentPath == filePath && m_thumbModel->rowCount() == pageSizes.size()) {
        return;
    }
    ++m_docId;
    m_currentPath = filePath;
    m_thumbModel->setDocument(m_docId, pageSizes);
    m_bookmarkTree->clear();
    m_worker->setDocument(filePath, m_docId);
}

void NavigationPanel::setCurrentPage(int oneBasedPage) {
    if (oneBasedPage < 1 || oneBasedPage > m_thumbModel->rowCount()) return;
    QModelIndex idx = m_thumbModel->index(oneBasedPage - 1, 0);
    if (m_thumbView->currentIndex() != idx) {
        m_thumbView->blockSignals(true);
        m_thumbView->setCurrentIndex(idx);
        if (isVisible() && m_tabs->currentWidget() == m_thumbView) {
            m_thumbView->scrollTo(idx, QAbstractItemView::EnsureVisible);
        }
        m_thumbView->blockSignals(false);
    }
}

void NavigationPanel::onOutlineLoaded(uint64_t docId, const QVector<OutlineItem> &items) {
    if (docId != m_docId) return;
    m_bookmarkTree->clear();
    if (m_currentPath.isEmpty()) return;

    if (items.isEmpty()) {
        auto *empty = new QTreeWidgetItem(m_bookmarkTree);
        empty->setText(0, "No bookmarks in this PDF");
        empty->setForeground(0, RefractionTheme::instance().sub);
        empty->setData(0, Qt::UserRole, -1);
        return;
    }

    QVector<QTreeWidgetItem *> levelStack;
    for (const OutlineItem &entry : items) {
        QTreeWidgetItem *node = nullptr;
        if (entry.level <= 0 || levelStack.isEmpty()) {
            node = new QTreeWidgetItem(m_bookmarkTree);
            levelStack.clear();
            levelStack.append(node);
        } else {
            while (levelStack.size() > entry.level) {
                levelStack.removeLast();
            }
            node = new QTreeWidgetItem(levelStack.last());
            levelStack.append(node);
        }
        node->setText(0, entry.title);
        node->setToolTip(0, entry.title);
        node->setData(0, Qt::UserRole, entry.pageIndex);
    }
    m_bookmarkTree->expandToDepth(0);
}

void NavigationPanel::onThumbClicked(const QModelIndex &index) {
    if (index.isValid()) {
        emit pageSelected(index.row() + 1);
    }
}

void NavigationPanel::onBookmarkActivated(QTreeWidgetItem *item, int) {
    if (!item) return;
    int pageIdx = item->data(0, Qt::UserRole).toInt();
    if (pageIdx >= 0) {
        emit pageSelected(pageIdx + 1);
    }
}
