#pragma once

#include <QString>
#include <QTableWidget>
#include <QThread>
#include <QVector>
#include <QWidget>

class IconButton;
class QCheckBox;
class QLabel;
class QLineEdit;
class QPushButton;

struct MergeTaskItem {
    QString path;
    QString displayName;
    QString pageRange;
};

class PdfMergeWorker : public QThread {
    Q_OBJECT
public:
    PdfMergeWorker(QVector<MergeTaskItem> items, QString outputPath, bool generateToc, QObject *parent = nullptr);

signals:
    void finishedMerge(bool success, QString message, QString outputPath);

protected:
    void run() override;

private:
    QVector<MergeTaskItem> m_items;
    QString m_outputPath;
    bool m_generateToc = false;
};

class DraggableTableWidget : public QTableWidget {
    Q_OBJECT
public:
    explicit DraggableTableWidget(QWidget *parent = nullptr);

protected:
    void dropEvent(QDropEvent *event) override;
    void keyPressEvent(QKeyEvent *event) override;
};

class ModalScrim : public QWidget {
    Q_OBJECT
public:
    ModalScrim(QWidget *parent, QWidget *overlay);
    void setOverlay(QWidget *overlay) { m_overlay = overlay; }

protected:
    void mousePressEvent(QMouseEvent *event) override;

private:
    void shakeOverlay();
    QWidget *m_overlay = nullptr;
};

class CombineFilesWidget : public QWidget {
    Q_OBJECT
public:
    explicit CombineFilesWidget(QWidget *parent = nullptr);

signals:
    void closeRequested();
    void openMergedPdfRequested(const QString &filePath);

private slots:
    void onAddFiles();
    void onRemoveSelected();
    void onBrowseOutputFolder();
    void onPreview();
    void onApply();
    void onMergeFinished(bool success, const QString &message, const QString &outputPath);

private:
    void refreshTheme();

    QLabel *m_logoLabel = nullptr;
    IconButton *m_closeBtn = nullptr;
    DraggableTableWidget *m_table = nullptr;
    QCheckBox *m_tocCheckbox = nullptr;
    QLineEdit *m_fileNameEdit = nullptr;
    QLineEdit *m_outputFolderEdit = nullptr;
    QPushButton *m_previewBtn = nullptr;
    QPushButton *m_applyBtn = nullptr;
    PdfMergeWorker *m_mergeWorker = nullptr;
};
