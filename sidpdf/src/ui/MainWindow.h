#pragma once

#include <QMainWindow>
#include <QStringList>

struct SidAudioEngine;
class CombineFilesWidget;
class IconButton;
class ModalScrim;
class NavigationPanel;
class PDFProgressBar;
class PdfViewport;
class QSplitter;
class QTabWidget;
class TimeRibbon;

class MainWindow : public QMainWindow {
    Q_OBJECT
public:
    explicit MainWindow(QWidget *parent = nullptr);
    ~MainWindow() override;

public slots:
    void openFilesInTabs(const QStringList &filePaths);

protected:
    void resizeEvent(QResizeEvent *event) override;
    bool eventFilter(QObject *obj, QEvent *event) override;

private slots:
    void openFile();
    void newEmptyTab();
    void closeTab(int index);
    void closeCurrentTab();
    void nextTab();
    void prevTab();
    void onCurrentTabChanged(int index);
    void toggleNavPanel(bool checked);
    void toggleTimer(bool checked);
    void toggleStopwatch(bool checked);
    void toggleCombine(bool checked);
    void closeCombineOverlay();
    void toggleMusic(bool checked);
    void promptGoToPage();
    void handleEscape();

private:
    QWidget *createLeftPanel();
    QWidget *createPdfContainer();
    PdfViewport *createTab(const QString &title = "New Tab");
    PdfViewport *currentViewport() const;
    void syncUiForActiveTab();
    void showCombineOverlay();
    void positionCombineOverlay();
    QString locateAudioFile() const;

    QSplitter *m_splitter = nullptr;
    NavigationPanel *m_navPanel = nullptr;
    QWidget *m_pdfContainer = nullptr;

    IconButton *m_openBtn = nullptr;
    IconButton *m_navBtn = nullptr;
    IconButton *m_timerBtn = nullptr;
    IconButton *m_stopwatchBtn = nullptr;
    IconButton *m_combineBtn = nullptr;
    IconButton *m_musicBtn = nullptr;
    IconButton *m_searchBtn = nullptr;
    IconButton *m_loupeBtn = nullptr;

    TimeRibbon *m_timeRibbon = nullptr;
    QTabWidget *m_tabs = nullptr;
    PDFProgressBar *m_progressBar = nullptr;

    ModalScrim *m_scrim = nullptr;
    CombineFilesWidget *m_combineOverlay = nullptr;
    SidAudioEngine *m_audio = nullptr;
};
