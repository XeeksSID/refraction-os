#include "MainWindow.h"
#include "CombineDialog.h"
#include "IconButton.h"
#include "NavigationPanel.h"
#include "PdfViewport.h"
#include "ProgressBar.h"
#include "RefractionTheme.h"
#include "TimeRibbon.h"
#include "audio_engine.h"

#include <QApplication>
#include <QCoreApplication>
#include <QDir>
#include <QEvent>
#include <QFileDialog>
#include <QFileInfo>
#include <QGraphicsDropShadowEffect>
#include <QInputDialog>
#include <QKeySequence>
#include <QMessageBox>
#include <QMouseEvent>
#include <QResizeEvent>
#include <QShortcut>
#include <QSplitter>
#include <QStandardPaths>
#include <QTabBar>
#include <QTabWidget>
#include <QVBoxLayout>
#include <QWidget>

static QString elideTabTitle(const QString &title) {
    if (title.length() <= 26) return title;
    return title.left(23) + "...";
}

MainWindow::MainWindow(QWidget *parent)
    : QMainWindow(parent) {
    /* Native QMainWindow (Server-Side Decorations) so Wayfire renders Refraction OS's
       calibrated 12px macOS traffic lights and matching Dark/Light titlebar. */
    setWindowTitle("SidPDF");
    setWindowIcon(RefractionTheme::instance().icon("app-pdf", QColor(), 64));
    resize(920, 620);
    setMinimumSize(520, 420);

    m_splitter = new QSplitter(this);
    m_splitter->addWidget(createLeftPanel());

    m_navPanel = new NavigationPanel(this);
    m_navPanel->hide();
    m_splitter->addWidget(m_navPanel);

    m_pdfContainer = createPdfContainer();
    m_splitter->addWidget(m_pdfContainer);
    m_splitter->setStretchFactor(0, 0);
    m_splitter->setStretchFactor(1, 0);
    m_splitter->setStretchFactor(2, 1);
    m_splitter->setHandleWidth(1);
    m_splitter->setSizes({ 44, 210, 786 });
    setCentralWidget(m_splitter);

    QString mp3Path = locateAudioFile();
    if (!mp3Path.isEmpty()) {
        m_audio = sid_audio_create(mp3Path.toUtf8().constData());
    }

    connect(m_navPanel, &NavigationPanel::pageSelected, this, [this](int page) {
        if (auto *vp = currentViewport()) vp->goToPage(page);
    });
    connect(m_progressBar, &PDFProgressBar::jumpRequested, this, &MainWindow::promptGoToPage);

    connect(&RefractionTheme::instance(), &RefractionTheme::changed, this, [this]() {
        qApp->setPalette(RefractionTheme::instance().palette());
        qApp->setStyleSheet(RefractionTheme::instance().appStyleSheet());
        if (auto *vp = currentViewport()) vp->viewport()->update();
    });

    createTab("New Tab");

    connect(new QShortcut(QKeySequence::Open, this), &QShortcut::activated, this, &MainWindow::openFile);
    connect(new QShortcut(QKeySequence::AddTab, this), &QShortcut::activated, this, &MainWindow::newEmptyTab);
    connect(new QShortcut(QKeySequence::Close, this), &QShortcut::activated, this, &MainWindow::closeCurrentTab);
    connect(new QShortcut(QKeySequence(Qt::CTRL | Qt::Key_Tab), this), &QShortcut::activated, this, &MainWindow::nextTab);
    connect(new QShortcut(QKeySequence(Qt::CTRL | Qt::SHIFT | Qt::Key_Tab), this), &QShortcut::activated, this, &MainWindow::prevTab);
    connect(new QShortcut(QKeySequence::Find, this), &QShortcut::activated, this, [this]() {
        if (auto *vp = currentViewport()) vp->openSearchBar();
    });
    connect(new QShortcut(QKeySequence(Qt::Key_F3), this), &QShortcut::activated, this, [this]() {
        if (auto *vp = currentViewport()) vp->findNext();
    });
    connect(new QShortcut(QKeySequence(Qt::SHIFT | Qt::Key_F3), this), &QShortcut::activated, this, [this]() {
        if (auto *vp = currentViewport()) vp->findPrevious();
    });
    connect(new QShortcut(QKeySequence(Qt::CTRL | Qt::Key_B), this), &QShortcut::activated, this, [this]() {
        m_navBtn->click();
    });
    connect(new QShortcut(QKeySequence(Qt::CTRL | Qt::Key_G), this), &QShortcut::activated, this, &MainWindow::promptGoToPage);
    connect(new QShortcut(QKeySequence(Qt::Key_Escape), this), &QShortcut::activated, this, &MainWindow::handleEscape);
}

MainWindow::~MainWindow() {
    sid_audio_destroy(m_audio);
}

QString MainWindow::locateAudioFile() const {
    const QString appDir = QCoreApplication::applicationDirPath();
    const QString localShare = QStandardPaths::writableLocation(QStandardPaths::GenericDataLocation);
    const QStringList candidates = {
        localShare + "/sidpdf/assets/binaural_study.mp3",
        "/usr/share/sidpdf/assets/binaural_study.mp3",
        "/usr/local/share/sidpdf/assets/binaural_study.mp3",
        appDir + "/assets/binaural_study.mp3",
        appDir + "/../assets/binaural_study.mp3",
        QDir::currentPath() + "/assets/binaural_study.mp3"
    };
    for (const QString &path : candidates) {
        if (QFileInfo::exists(path)) return QFileInfo(path).absoluteFilePath();
    }
    return {};
}

QWidget *MainWindow::createLeftPanel() {
    auto *panel = new QWidget(this);
    panel->setObjectName("LeftPanel");
    panel->setAttribute(Qt::WA_StyledBackground, true);
    panel->setFixedWidth(44);

    auto *layout = new QVBoxLayout(panel);
    layout->setContentsMargins(5, 8, 5, 8);
    layout->setSpacing(6);

    auto makeBtn = [&](const QString &iconKey, const QString &tip, bool checkable) {
        auto *btn = new IconButton(iconKey, QSize(20, 20), panel);
        btn->setFixedSize(34, 34);
        btn->setCheckable(checkable);
        btn->setToolTip(tip);
        layout->addWidget(btn, 0, Qt::AlignHCenter);
        return btn;
    };

    m_openBtn = makeBtn("open", "Open PDF(s) in Tabs (Ctrl+O)", false);
    connect(m_openBtn, &QPushButton::clicked, this, &MainWindow::openFile);

    m_navBtn = makeBtn("sidebar", "Pages & Bookmarks (Ctrl+B)", true);
    connect(m_navBtn, &QPushButton::toggled, this, &MainWindow::toggleNavPanel);

    m_timerBtn = makeBtn("timer", "Countdown Timer", true);
    connect(m_timerBtn, &QPushButton::toggled, this, &MainWindow::toggleTimer);

    m_stopwatchBtn = makeBtn("stopwatch", "Stopwatch", true);
    connect(m_stopwatchBtn, &QPushButton::toggled, this, &MainWindow::toggleStopwatch);

    m_combineBtn = makeBtn("combine", "Combine PDFs", true);
    connect(m_combineBtn, &QPushButton::toggled, this, &MainWindow::toggleCombine);

    m_musicBtn = makeBtn("music", "Binaural Study Audio", true);
    connect(m_musicBtn, &QPushButton::toggled, this, &MainWindow::toggleMusic);

    m_searchBtn = makeBtn("search", "Find in PDF (Ctrl+F)", false);
    connect(m_searchBtn, &QPushButton::clicked, this, [this]() {
        if (auto *vp = currentViewport()) vp->openSearchBar();
    });

    m_loupeBtn = makeBtn("loupe", "Hover Zoom Loupe (or hold Z)", true);
    connect(m_loupeBtn, &QPushButton::toggled, this, [this](bool on) {
        if (auto *vp = currentViewport()) vp->setLoupeEnabled(on);
    });

    layout->addStretch();
    return panel;
}

QWidget *MainWindow::createPdfContainer() {
    auto *container = new QWidget(this);
    auto *layout = new QVBoxLayout(container);
    layout->setContentsMargins(0, 0, 0, 0);
    layout->setSpacing(0);

    m_timeRibbon = new TimeRibbon(container);
    layout->addWidget(m_timeRibbon);

    m_tabs = new QTabWidget(container);
    m_tabs->setDocumentMode(true);
    m_tabs->setTabsClosable(true);
    m_tabs->setMovable(true);
    m_tabs->setElideMode(Qt::ElideRight);
    m_tabs->tabBar()->installEventFilter(this);

    auto *newTabBtn = new IconButton("plus", QSize(16, 16), m_tabs);
    newTabBtn->setFixedSize(28, 28);
    newTabBtn->setToolTip("New Tab (Ctrl+T)");
    connect(newTabBtn, &QPushButton::clicked, this, &MainWindow::newEmptyTab);
    m_tabs->setCornerWidget(newTabBtn, Qt::TopRightCorner);

    connect(m_tabs, &QTabWidget::tabCloseRequested, this, &MainWindow::closeTab);
    connect(m_tabs, &QTabWidget::currentChanged, this, &MainWindow::onCurrentTabChanged);
    layout->addWidget(m_tabs, 1);

    m_progressBar = new PDFProgressBar(container);
    layout->addWidget(m_progressBar);
    return container;
}

PdfViewport *MainWindow::createTab(const QString &title) {
    auto *vp = new PdfViewport(m_tabs);
    connect(vp, &PdfViewport::pageChanged, this, [this, vp](int cur, int total) {
        if (vp != currentViewport()) return;
        m_progressBar->updateProgress(cur, total);
        m_navPanel->setCurrentPage(cur);
    });
    connect(vp, &PdfViewport::documentLoaded, this, [this, vp](const QString &path, const QVector<QSizeF> &sizes) {
        int idx = m_tabs->indexOf(vp);
        if (idx >= 0) m_tabs->setTabToolTip(idx, path);
        if (vp == currentViewport()) {
            m_navPanel->setDocument(path, sizes);
            m_navPanel->setCurrentPage(vp->currentPage());
            m_progressBar->updateProgress(vp->currentPage(), vp->pageCount());
        }
    });
    connect(vp, &PdfViewport::documentTitleChanged, this, [this, vp](const QString &docTitle) {
        int idx = m_tabs->indexOf(vp);
        if (idx >= 0) m_tabs->setTabText(idx, elideTabTitle(docTitle));
        if (vp == currentViewport()) setWindowTitle(docTitle + " - SidPDF");
    });
    connect(vp, &PdfViewport::openFailed, this, [this](const QString &err) {
        QMessageBox::critical(this, "Failed to open PDF", err);
    });
    connect(vp, &PdfViewport::loupeToggled, this, [this, vp](bool on) {
        if (vp != currentViewport()) return;
        m_loupeBtn->blockSignals(true);
        m_loupeBtn->setChecked(on);
        m_loupeBtn->blockSignals(false);
    });
    connect(vp, &PdfViewport::openFilesRequested, this, &MainWindow::openFilesInTabs);

    int idx = m_tabs->addTab(vp, elideTabTitle(title));
    m_tabs->setCurrentIndex(idx);
    return vp;
}

PdfViewport *MainWindow::currentViewport() const {
    return m_tabs ? qobject_cast<PdfViewport *>(m_tabs->currentWidget()) : nullptr;
}

void MainWindow::syncUiForActiveTab() {
    auto *vp = currentViewport();
    if (!vp) {
        setWindowTitle("SidPDF");
        m_progressBar->updateProgress(0, 0);
        m_navPanel->clearDocument();
        return;
    }
    setWindowTitle(vp->documentTitle().isEmpty() ? "SidPDF" : (vp->documentTitle() + " - SidPDF"));
    m_progressBar->updateProgress(vp->currentPage(), vp->pageCount());
    if (vp->filePath().isEmpty() || vp->pageSizes().isEmpty()) {
        m_navPanel->clearDocument();
    } else {
        m_navPanel->setDocument(vp->filePath(), vp->pageSizes());
        m_navPanel->setCurrentPage(vp->currentPage());
    }
    m_loupeBtn->blockSignals(true);
    m_loupeBtn->setChecked(vp->isLoupeEnabled());
    m_loupeBtn->blockSignals(false);
    vp->setFocus();
}

void MainWindow::onCurrentTabChanged(int) {
    syncUiForActiveTab();
}

void MainWindow::newEmptyTab() {
    createTab("New Tab");
}

void MainWindow::closeTab(int index) {
    if (index < 0 || index >= m_tabs->count()) return;
    QWidget *w = m_tabs->widget(index);
    m_tabs->removeTab(index);
    if (w) w->deleteLater();
    if (m_tabs->count() == 0) {
        createTab("New Tab");
    }
    syncUiForActiveTab();
}

void MainWindow::closeCurrentTab() {
    closeTab(m_tabs->currentIndex());
}

void MainWindow::nextTab() {
    int count = m_tabs->count();
    if (count > 1) m_tabs->setCurrentIndex((m_tabs->currentIndex() + 1) % count);
}

void MainWindow::prevTab() {
    int count = m_tabs->count();
    if (count > 1) m_tabs->setCurrentIndex((m_tabs->currentIndex() - 1 + count) % count);
}

void MainWindow::openFile() {
    QStringList paths = QFileDialog::getOpenFileNames(
        this, "Open PDF File(s)", "", "PDF Files (*.pdf);;All Files (*)"
    );
    if (!paths.isEmpty()) openFilesInTabs(paths);
}

void MainWindow::openFilesInTabs(const QStringList &filePaths) {
    for (const QString &rawPath : filePaths) {
        QFileInfo fi(rawPath);
        if (!fi.exists() || !fi.isFile()) continue;
        QString canonical = fi.canonicalFilePath();

        int existingIdx = -1;
        for (int i = 0; i < m_tabs->count(); ++i) {
            auto *vp = qobject_cast<PdfViewport *>(m_tabs->widget(i));
            if (vp && !vp->filePath().isEmpty() &&
                QFileInfo(vp->filePath()).canonicalFilePath() == canonical) {
                existingIdx = i;
                break;
            }
        }
        if (existingIdx >= 0) {
            m_tabs->setCurrentIndex(existingIdx);
            continue;
        }

        auto *cur = currentViewport();
        if (cur && cur->filePath().isEmpty()) {
            m_tabs->setTabText(m_tabs->currentIndex(), elideTabTitle(fi.fileName()));
            cur->openPdf(canonical);
        } else {
            auto *vp = createTab(fi.fileName());
            vp->openPdf(canonical);
        }
    }
}

bool MainWindow::eventFilter(QObject *obj, QEvent *event) {
    if (m_tabs && obj == m_tabs->tabBar() && event->type() == QEvent::MouseButtonRelease) {
        auto *me = static_cast<QMouseEvent *>(event);
        if (me->button() == Qt::MiddleButton) {
            int idx = m_tabs->tabBar()->tabAt(me->position().toPoint());
            if (idx >= 0) {
                closeTab(idx);
                return true;
            }
        }
    }
    return QMainWindow::eventFilter(obj, event);
}

void MainWindow::toggleNavPanel(bool checked) {
    m_navPanel->setVisible(checked);
    if (checked) {
        if (auto *vp = currentViewport()) m_navPanel->setCurrentPage(vp->currentPage());
    }
}

void MainWindow::toggleTimer(bool checked) {
    m_timeRibbon->setTimerVisible(checked);
}

void MainWindow::toggleStopwatch(bool checked) {
    m_timeRibbon->setStopwatchVisible(checked);
}

void MainWindow::toggleCombine(bool checked) {
    if (checked) showCombineOverlay();
    else closeCombineOverlay();
}

void MainWindow::promptGoToPage() {
    auto *vp = currentViewport();
    if (!vp || vp->pageCount() <= 0) return;
    bool ok = false;
    int target = QInputDialog::getInt(
        this, "Go to Page",
        QString("Enter page number (1 - %1):").arg(vp->pageCount()),
        qMax(1, vp->currentPage()), 1, vp->pageCount(), 1, &ok
    );
    if (ok) vp->goToPage(target);
}

void MainWindow::handleEscape() {
    auto *vp = currentViewport();
    if (m_combineOverlay && m_combineOverlay->isVisible()) {
        closeCombineOverlay();
    } else if (vp && vp->isSearchBarVisible()) {
        vp->closeSearchBar();
    } else if (vp && vp->isLoupeEnabled()) {
        vp->setLoupeEnabled(false);
    }
}

void MainWindow::showCombineOverlay() {
    m_splitter->setEnabled(false);
    if (!m_scrim) {
        m_scrim = new ModalScrim(this, nullptr);
    }
    if (!m_combineOverlay) {
        m_combineOverlay = new CombineFilesWidget(this);
        auto *shadow = new QGraphicsDropShadowEffect(m_combineOverlay);
        shadow->setBlurRadius(20);
        shadow->setXOffset(4);
        shadow->setYOffset(4);
        shadow->setColor(Qt::black);
        m_combineOverlay->setGraphicsEffect(shadow);

        connect(m_combineOverlay, &CombineFilesWidget::closeRequested,
                this, &MainWindow::closeCombineOverlay);
        connect(m_combineOverlay, &CombineFilesWidget::openMergedPdfRequested,
                this, [this](const QString &path) { openFilesInTabs({ path }); });
        m_scrim->setOverlay(m_combineOverlay);
    }
    m_scrim->setGeometry(rect());
    positionCombineOverlay();
    m_scrim->show();
    m_scrim->raise();
    m_combineOverlay->show();
    m_combineOverlay->raise();
}

void MainWindow::closeCombineOverlay() {
    m_splitter->setEnabled(true);
    if (m_combineBtn->isChecked()) {
        m_combineBtn->blockSignals(true);
        m_combineBtn->setChecked(false);
        m_combineBtn->blockSignals(false);
    }
    if (m_combineOverlay) {
        m_combineOverlay->deleteLater();
        m_combineOverlay = nullptr;
    }
    if (m_scrim) {
        m_scrim->deleteLater();
        m_scrim = nullptr;
    }
}

void MainWindow::positionCombineOverlay() {
    if (!m_combineOverlay) return;
    int overlayW = qMax(540, static_cast<int>(width() * 0.8));
    int overlayH = qMax(420, static_cast<int>(height() * 0.8));
    overlayW = qMin(overlayW, width() - 24);
    overlayH = qMin(overlayH, height() - 24);
    m_combineOverlay->setFixedSize(overlayW, overlayH);

    QRect containerGeo = m_pdfContainer->geometry();
    int x = containerGeo.x() + (containerGeo.width() - overlayW) / 2;
    int y = containerGeo.y() + (containerGeo.height() - overlayH) / 2;
    x = qMax(12, qMin(x, width() - overlayW - 12));
    y = qMax(12, qMin(y, height() - overlayH - 12));
    m_combineOverlay->move(x, y);
}

void MainWindow::resizeEvent(QResizeEvent *event) {
    QMainWindow::resizeEvent(event);
    if (m_scrim && m_scrim->isVisible()) {
        m_scrim->setGeometry(rect());
    }
    if (m_combineOverlay && m_combineOverlay->isVisible()) {
        positionCombineOverlay();
    }
}

void MainWindow::toggleMusic(bool checked) {
    if (!m_audio) {
        m_musicBtn->setChecked(false);
        QMessageBox::information(
            this, "Study Audio Not Installed",
            "Place an MP3 at ~/.local/share/sidpdf/assets/binaural_study.mp3\n"
            "(or /usr/share/sidpdf/assets/binaural_study.mp3) to enable study audio."
        );
        return;
    }
    sid_audio_set_playing(m_audio, checked ? 1 : 0);
}
