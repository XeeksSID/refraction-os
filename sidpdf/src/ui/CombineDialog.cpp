#include "CombineDialog.h"
#include "IconButton.h"
#include "RefractionTheme.h"
#include "pdf_engine.h"
#include "pdf_merger.h"

#include <QAbstractItemView>
#include <QCheckBox>
#include <QDialog>
#include <QDir>
#include <QDropEvent>
#include <QEasingCurve>
#include <QFileDialog>
#include <QFileInfo>
#include <QHBoxLayout>
#include <QHeaderView>
#include <QImage>
#include <QKeyEvent>
#include <QLabel>
#include <QLineEdit>
#include <QMessageBox>
#include <QMouseEvent>
#include <QPixmap>
#include <QPropertyAnimation>
#include <QPushButton>
#include <QScrollArea>
#include <QSet>
#include <QVBoxLayout>
#include <algorithm>
#include <functional>
#include <iterator>
#include <vector>

PdfMergeWorker::PdfMergeWorker(QVector<MergeTaskItem> items, QString outputPath, bool generateToc, QObject *parent)
    : QThread(parent), m_items(std::move(items)), m_outputPath(std::move(outputPath)), m_generateToc(generateToc) {}

void PdfMergeWorker::run() {
    std::vector<QByteArray> pathBytes;
    std::vector<QByteArray> nameBytes;
    std::vector<QByteArray> rangeBytes;
    std::vector<SidMergeItem> cItems;

    pathBytes.reserve(m_items.size());
    nameBytes.reserve(m_items.size());
    rangeBytes.reserve(m_items.size());
    cItems.reserve(m_items.size());

    for (const auto &it : m_items) {
        pathBytes.push_back(it.path.toUtf8());
        nameBytes.push_back(it.displayName.toUtf8());
        rangeBytes.push_back(it.pageRange.toUtf8());
        cItems.push_back({
            pathBytes.back().constData(),
            nameBytes.back().constData(),
            rangeBytes.back().constData()
        });
    }

    char errBuf[512] = {0};
    QByteArray outUtf8 = m_outputPath.toUtf8();
    int ok = sid_pdf_merge(
        cItems.data(),
        static_cast<int>(cItems.size()),
        outUtf8.constData(),
        m_generateToc ? 1 : 0,
        errBuf,
        sizeof(errBuf)
    );

    if (ok) {
        emit finishedMerge(true, "PDFs combined successfully!", m_outputPath);
    } else {
        emit finishedMerge(false, QString("Error while merging: %1").arg(QString::fromUtf8(errBuf)), QString());
    }
}

DraggableTableWidget::DraggableTableWidget(QWidget *parent)
    : QTableWidget(parent) {
    setDragEnabled(true);
    setAcceptDrops(true);
    setDropIndicatorShown(true);
    setDragDropMode(QAbstractItemView::InternalMove);
    setDragDropOverwriteMode(false);
    setSelectionBehavior(QAbstractItemView::SelectRows);
    setEditTriggers(QAbstractItemView::DoubleClicked);
    setVerticalScrollMode(QAbstractItemView::ScrollPerPixel);
    setHorizontalScrollMode(QAbstractItemView::ScrollPerPixel);
}

void DraggableTableWidget::dropEvent(QDropEvent *event) {
    if (event->source() == this && event->dropAction() == Qt::MoveAction) {
        int dropRow = indexAt(event->position().toPoint()).row();
        if (dropRow == -1) dropRow = rowCount();

        QSet<int> rowSet;
        for (const QModelIndex &idx : selectedIndexes()) {
            rowSet.insert(idx.row());
        }
        QList<int> selectedRows = rowSet.values();
        std::sort(selectedRows.begin(), selectedRows.end());

        int rowsAboveDrop = 0;
        for (int r : selectedRows) {
            if (r < dropRow) ++rowsAboveDrop;
        }
        dropRow -= rowsAboveDrop;

        QVector<QVector<QTableWidgetItem *>> rowsData;
        for (int i = selectedRows.size() - 1; i >= 0; --i) {
            int r = selectedRows[i];
            QVector<QTableWidgetItem *> rowItems;
            rowItems.reserve(columnCount());
            for (int c = 0; c < columnCount(); ++c) {
                rowItems.append(takeItem(r, c));
            }
            rowsData.append(rowItems);
            removeRow(r);
        }
        std::reverse(rowsData.begin(), rowsData.end());

        dropRow = std::clamp(dropRow, 0, rowCount());
        for (const auto &rowItems : rowsData) {
            insertRow(dropRow);
            for (int c = 0; c < rowItems.size(); ++c) {
                setItem(dropRow, c, rowItems[c]);
            }
            ++dropRow;
        }
        event->acceptProposedAction();
    } else {
        QTableWidget::dropEvent(event);
    }
}

void DraggableTableWidget::keyPressEvent(QKeyEvent *event) {
    if (event->key() == Qt::Key_Delete || event->key() == Qt::Key_Backspace) {
        QSet<int> rowSet;
        for (const QModelIndex &idx : selectedIndexes()) {
            rowSet.insert(idx.row());
        }
        QList<int> rows = rowSet.values();
        std::sort(rows.begin(), rows.end(), std::greater<int>());
        for (int r : rows) {
            removeRow(r);
        }
        return;
    }
    QTableWidget::keyPressEvent(event);
}

ModalScrim::ModalScrim(QWidget *parent, QWidget *overlay)
    : QWidget(parent), m_overlay(overlay) {
    setAttribute(Qt::WA_StyledBackground, true);
    setGeometry(parent->rect());
    setStyleSheet("background: rgba(0, 0, 0, 0.38);");
}

void ModalScrim::mousePressEvent(QMouseEvent *event) {
    if (m_overlay) {
        QPoint globalClick = mapToGlobal(event->position().toPoint());
        QRect overlayGlobal(m_overlay->mapToGlobal(QPoint(0, 0)), m_overlay->size());
        if (!overlayGlobal.contains(globalClick)) {
            shakeOverlay();
        }
    }
    event->accept();
}

void ModalScrim::shakeOverlay() {
    if (!m_overlay) return;
    QPoint orig = m_overlay->pos();
    auto *anim = new QPropertyAnimation(m_overlay, "pos", this);
    anim->setDuration(300);
    anim->setEasingCurve(QEasingCurve::InOutCubic);

    const int offsets[] = { 0, 14, -14, 9, -9, 4, -4, 0 };
    const int count = static_cast<int>(std::size(offsets));
    for (int i = 0; i < count; ++i) {
        double t = static_cast<double>(i) / (count - 1);
        anim->setKeyValueAt(t, QPoint(orig.x() + offsets[i], orig.y()));
    }
    anim->start(QAbstractAnimation::DeleteWhenStopped);
}

CombineFilesWidget::CombineFilesWidget(QWidget *parent)
    : QWidget(parent) {
    setObjectName("CombineFilesWidget");
    setAttribute(Qt::WA_StyledBackground, true);

    auto *mainLayout = new QVBoxLayout(this);
    mainLayout->setContentsMargins(0, 0, 0, 0);
    mainLayout->setSpacing(0);

    auto *topBar = new QHBoxLayout();
    topBar->setContentsMargins(14, 10, 12, 4);
    topBar->setSpacing(8);

    m_logoLabel = new QLabel(this);
    m_logoLabel->setFixedSize(28, 28);
    m_logoLabel->setScaledContents(true);

    auto *titleLabel = new QLabel("Combine Files", this);
    titleLabel->setObjectName("TitleLabel");

    auto *addBtn = new QPushButton("Add file", this);
    addBtn->setFixedHeight(30);
    connect(addBtn, &QPushButton::clicked, this, &CombineFilesWidget::onAddFiles);

    auto *removeBtn = new QPushButton("Remove", this);
    removeBtn->setFixedHeight(30);
    connect(removeBtn, &QPushButton::clicked, this, &CombineFilesWidget::onRemoveSelected);

    m_closeBtn = new IconButton("close", QSize(18, 18), this);
    m_closeBtn->setFixedSize(28, 28);
    m_closeBtn->setToolTip("Close (Esc)");
    connect(m_closeBtn, &QPushButton::clicked, this, &CombineFilesWidget::closeRequested);

    topBar->addWidget(m_logoLabel, 0, Qt::AlignVCenter);
    topBar->addWidget(titleLabel, 0, Qt::AlignVCenter);
    topBar->addStretch(1);
    topBar->addWidget(addBtn);
    topBar->addWidget(removeBtn);
    topBar->addSpacing(6);
    topBar->addWidget(m_closeBtn, 0, Qt::AlignVCenter);
    mainLayout->addLayout(topBar);

    auto *middleLayout = new QHBoxLayout();
    middleLayout->setContentsMargins(14, 10, 14, 14);
    middleLayout->setSpacing(12);

    m_table = new DraggableTableWidget(this);
    m_table->setColumnCount(3);
    m_table->setHorizontalHeaderLabels({ "Name", "Pages", "Page Range" });
    m_table->verticalHeader()->setVisible(false);
    m_table->horizontalHeader()->setStretchLastSection(true);
    m_table->setColumnWidth(0, 260);
    m_table->setColumnWidth(1, 65);
    m_table->setToolTip("Drag rows to reorder. Double-click Page Range (e.g. All, 1-5, 1-3,7). Press Delete to remove.");
    middleLayout->addWidget(m_table, 2);

    auto *rightPanel = new QVBoxLayout();
    rightPanel->setSpacing(8);

    m_tocCheckbox = new QCheckBox("Add a new table of contents page", this);
    rightPanel->addWidget(m_tocCheckbox);

    rightPanel->addWidget(new QLabel("File Name", this));
    m_fileNameEdit = new QLineEdit("Combined.pdf", this);
    rightPanel->addWidget(m_fileNameEdit);

    rightPanel->addWidget(new QLabel("Output Folder", this));
    auto *folderRow = new QHBoxLayout();
    m_outputFolderEdit = new QLineEdit("Save to source folder", this);
    auto *browseBtn = new QPushButton("Browse", this);
    browseBtn->setFixedHeight(30);
    connect(browseBtn, &QPushButton::clicked, this, &CombineFilesWidget::onBrowseOutputFolder);
    folderRow->addWidget(m_outputFolderEdit, 1);
    folderRow->addWidget(browseBtn);
    rightPanel->addLayout(folderRow);

    rightPanel->addStretch(1);

    m_previewBtn = new QPushButton("Preview", this);
    m_previewBtn->setFixedHeight(32);
    connect(m_previewBtn, &QPushButton::clicked, this, &CombineFilesWidget::onPreview);
    rightPanel->addWidget(m_previewBtn);

    m_applyBtn = new QPushButton("Apply", this);
    m_applyBtn->setFixedHeight(34);
    connect(m_applyBtn, &QPushButton::clicked, this, &CombineFilesWidget::onApply);
    rightPanel->addWidget(m_applyBtn);

    middleLayout->addLayout(rightPanel, 1);
    mainLayout->addLayout(middleLayout, 1);

    refreshTheme();
    connect(&RefractionTheme::instance(), &RefractionTheme::changed, this, &CombineFilesWidget::refreshTheme);
}

void CombineFilesWidget::refreshTheme() {
    const auto &t = RefractionTheme::instance();
    m_logoLabel->setPixmap(t.icon("combine", t.accent, 56).pixmap(28, 28));
    const QString btnFg = t.isLight ? "#ffffff" : "#0b1016";
    m_applyBtn->setStyleSheet(
        QString("QPushButton { background-color: %1; color: %2; border: 1px solid %1; font-weight: 600; border-radius: 6px; }"
                "QPushButton:hover { opacity: 0.92; }"
                "QPushButton:disabled { opacity: 0.55; }")
            .arg(t.accent.name(), btnFg));
}

void CombineFilesWidget::onAddFiles() {
    const QStringList files = QFileDialog::getOpenFileNames(
        this, "Select PDF Files", "", "PDF Files (*.pdf)"
    );
    for (const QString &path : files) {
        QFileInfo fi(path);
        if (!fi.isFile()) continue;

        int pages = sid_pdf_quick_page_count(path.toUtf8().constData());
        int row = m_table->rowCount();
        m_table->insertRow(row);

        auto *nameItem = new QTableWidgetItem(fi.fileName());
        nameItem->setToolTip(fi.absoluteFilePath());
        nameItem->setData(Qt::UserRole, fi.absoluteFilePath());
        nameItem->setFlags(nameItem->flags() & ~Qt::ItemIsEditable);
        m_table->setItem(row, 0, nameItem);

        auto *countItem = new QTableWidgetItem(QString::number(pages));
        countItem->setTextAlignment(Qt::AlignCenter);
        countItem->setFlags(countItem->flags() & ~Qt::ItemIsEditable);
        m_table->setItem(row, 1, countItem);

        auto *rangeItem = new QTableWidgetItem("All");
        rangeItem->setTextAlignment(Qt::AlignCenter);
        m_table->setItem(row, 2, rangeItem);
    }
}

void CombineFilesWidget::onRemoveSelected() {
    QSet<int> rowSet;
    for (QTableWidgetItem *item : m_table->selectedItems()) {
        rowSet.insert(item->row());
    }
    QList<int> rows = rowSet.values();
    std::sort(rows.begin(), rows.end(), std::greater<int>());
    for (int r : rows) {
        m_table->removeRow(r);
    }
}

void CombineFilesWidget::onBrowseOutputFolder() {
    QString folder = QFileDialog::getExistingDirectory(this, "Select Output Folder", "");
    if (!folder.isEmpty()) {
        m_outputFolderEdit->setText(folder);
    }
}

void CombineFilesWidget::onPreview() {
    QSet<int> rowSet;
    for (QTableWidgetItem *item : m_table->selectedItems()) {
        rowSet.insert(item->row());
    }
    if (rowSet.isEmpty()) {
        QMessageBox::information(this, "Preview", "Select a PDF row first.");
        return;
    }

    int row = *std::min_element(rowSet.begin(), rowSet.end());
    QTableWidgetItem *nameItem = m_table->item(row, 0);
    if (!nameItem) return;

    QString pdfPath = nameItem->data(Qt::UserRole).toString();
    char errBuf[256] = {0};
    SidPdfDoc *doc = sid_pdf_open(pdfPath.toUtf8().constData(), errBuf, sizeof(errBuf));
    if (!doc) {
        QMessageBox::warning(this, "Preview Failed", QString::fromUtf8(errBuf));
        return;
    }

    SidRenderedPage page;
    bool ok = sid_pdf_render_page(doc, 0, 1.0f, &page) != 0;
    sid_pdf_close(doc);
    if (!ok) {
        QMessageBox::warning(this, "Preview Failed", "Could not render first page.");
        return;
    }

    QImage img(
        page.pixels, page.width, page.height, page.stride,
        QImage::Format_RGB888,
        [](void *ptr) { sid_pdf_free_buffer(ptr); },
        page.pixels
    );

    QDialog dlg(this);
    dlg.setWindowTitle("Preview (Page 1) - " + nameItem->text());
    dlg.resize(520, 680);
    auto *layout = new QVBoxLayout(&dlg);
    auto *scroll = new QScrollArea(&dlg);
    auto *imgLabel = new QLabel(scroll);
    imgLabel->setAlignment(Qt::AlignCenter);
    imgLabel->setPixmap(QPixmap::fromImage(img));
    scroll->setWidget(imgLabel);
    scroll->setWidgetResizable(true);
    layout->addWidget(scroll);
    dlg.exec();
}

void CombineFilesWidget::onApply() {
    int rows = m_table->rowCount();
    if (rows == 0) {
        QMessageBox::warning(this, "Warning", "No PDFs in the list.");
        return;
    }

    QVector<MergeTaskItem> items;
    items.reserve(rows);
    for (int r = 0; r < rows; ++r) {
        QTableWidgetItem *nameItem = m_table->item(r, 0);
        QTableWidgetItem *rangeItem = m_table->item(r, 2);
        if (!nameItem) continue;
        items.push_back({
            nameItem->data(Qt::UserRole).toString(),
            nameItem->text(),
            rangeItem ? rangeItem->text().trimmed() : "All"
        });
    }

    QString outName = m_fileNameEdit->text().trimmed();
    if (outName.isEmpty()) {
        QMessageBox::warning(this, "Warning", "Please specify a File Name.");
        return;
    }
    if (!outName.endsWith(".pdf", Qt::CaseInsensitive)) {
        outName += ".pdf";
    }

    QString folderText = m_outputFolderEdit->text().trimmed();
    QString outPath;
    if (folderText.isEmpty() || folderText.compare("save to source folder", Qt::CaseInsensitive) == 0) {
        outPath = QFileInfo(items.first().path).absoluteDir().filePath(outName);
    } else {
        if (!QDir(folderText).exists()) {
            QMessageBox::warning(this, "Warning", "Folder does not exist:\n" + folderText);
            return;
        }
        outPath = QDir(folderText).filePath(outName);
    }

    m_applyBtn->setEnabled(false);
    m_applyBtn->setText("Merging...");

    m_mergeWorker = new PdfMergeWorker(items, outPath, m_tocCheckbox->isChecked(), this);
    connect(m_mergeWorker, &PdfMergeWorker::finishedMerge, this, &CombineFilesWidget::onMergeFinished);
    connect(m_mergeWorker, &QThread::finished, m_mergeWorker, &QObject::deleteLater);
    m_mergeWorker->start();
}

void CombineFilesWidget::onMergeFinished(bool success, const QString &message, const QString &outputPath) {
    m_applyBtn->setEnabled(true);
    m_applyBtn->setText("Apply");
    m_mergeWorker = nullptr;

    if (success) {
        auto reply = QMessageBox::information(
            this, "Success",
            message + "\n\nSaved to:\n" + outputPath + "\n\nOpen the combined PDF in SidPDF now?",
            QMessageBox::Yes | QMessageBox::No, QMessageBox::Yes
        );
        if (reply == QMessageBox::Yes) {
            emit closeRequested();
            emit openMergedPdfRequested(outputPath);
        }
    } else {
        QMessageBox::critical(this, "Error", message);
    }
}
