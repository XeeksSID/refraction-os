#include "RefractionTheme.h"

#include <QDir>
#include <QFile>
#include <QFileInfo>
#include <QHash>
#include <QJsonDocument>
#include <QJsonObject>
#include <QPainter>
#include <QPixmap>
#include <QSvgRenderer>
#include <QTimer>

RefractionTheme &RefractionTheme::instance() {
    static RefractionTheme inst;
    return inst;
}

RefractionTheme::RefractionTheme() : QObject(nullptr) {
    m_path = QDir::homePath() + "/.config/refraction/theme.json";
    connect(&m_watcher, &QFileSystemWatcher::fileChanged, this, [this]() {
        QTimer::singleShot(40, this, [this]() {
            ensureWatch();
            reload();
        });
    });
    connect(&m_watcher, &QFileSystemWatcher::directoryChanged, this, [this]() {
        ensureWatch();
        reload();
    });
    ensureWatch();
    reload();
}

void RefractionTheme::ensureWatch() {
    QFileInfo fi(m_path);
    const QString dir = fi.absolutePath();
    if (QDir(dir).exists() && !m_watcher.directories().contains(dir)) m_watcher.addPath(dir);
    if (fi.exists() && !m_watcher.files().contains(m_path)) m_watcher.addPath(m_path);
}

void RefractionTheme::reload() {
    isLight = false;
    accent = QColor("#73a9c6");
    QFile f(m_path);
    if (f.open(QIODevice::ReadOnly)) {
        const auto obj = QJsonDocument::fromJson(f.readAll()).object();
        isLight = obj.value("mode").toString("dark").compare("light", Qt::CaseInsensitive) == 0;
        QColor parsed(obj.value("accent").toString("#73a9c6"));
        if (parsed.isValid()) accent = parsed;
    }
    if (isLight) {
        bg = QColor("#f4efe8");
        panel = QColor("#ebe4da");
        surface = QColor("#faf6f0");
        fg = QColor("#1e293b");
        sub = QColor("#64748b");
        border = QColor("#d5ccc0");
    } else {
        bg = QColor("#131922");
        panel = QColor("#151b24");
        surface = QColor("#1a222e");
        fg = QColor("#e2e8f0");
        sub = QColor("#94a3b8");
        border = QColor("#263142");
    }
    emit changed();
}

QIcon RefractionTheme::icon(const QString &name, const QColor &tint, int px) const {
    static const QHash<QString, QByteArray> kSvg = {
        // Warm amber macOS folder
        {"open", R"SVG(<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24"><path d="M3 6a2 2 0 0 1 2-2h4.2l2 2H19a2 2 0 0 1 2 2v10a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2V6z" fill="#f59e0b" fill-opacity="0.28" stroke="#fbbf24" stroke-width="1.9" stroke-linejoin="round"/><path d="M3 9h18v9a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2V9z" fill="#fbbf24" fill-opacity="0.45" stroke="#f59e0b" stroke-width="1.7" stroke-linejoin="round"/></svg>)SVG"},
        // Sky-blue pages & bookmarks drawer
        {"sidebar", R"SVG(<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24"><rect x="3" y="4" width="18" height="16" rx="2.5" fill="#38bdf8" fill-opacity="0.16" stroke="#38bdf8" stroke-width="1.9"/><rect x="3" y="4" width="6.5" height="16" rx="2" fill="#0ea5e9" fill-opacity="0.55"/><line x1="9.5" y1="4" x2="9.5" y2="20" stroke="#38bdf8" stroke-width="1.8"/><line x1="12.5" y1="9" x2="18" y2="9" stroke="#bae6fd" stroke-width="1.8" stroke-linecap="round"/><line x1="12.5" y1="13" x2="18" y2="13" stroke="#7dd3fc" stroke-width="1.8" stroke-linecap="round"/><line x1="12.5" y1="17" x2="16" y2="17" stroke="#7dd3fc" stroke-width="1.8" stroke-linecap="round"/></svg>)SVG"},
        // Coral-red countdown timer
        {"timer", R"SVG(<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24"><line x1="9.5" y1="2.5" x2="14.5" y2="2.5" stroke="#f87171" stroke-width="2.1" stroke-linecap="round"/><circle cx="12" cy="13.5" r="7.5" fill="#ef4444" fill-opacity="0.22" stroke="#f87171" stroke-width="2"/><line x1="12" y1="13.5" x2="15.5" y2="10" stroke="#fca5a5" stroke-width="2.1" stroke-linecap="round"/><circle cx="12" cy="13.5" r="1.4" fill="#f87171"/></svg>)SVG"},
        // Emerald-green stopwatch
        {"stopwatch", R"SVG(<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24"><circle cx="12" cy="12" r="8.5" fill="#10b981" fill-opacity="0.22" stroke="#34d399" stroke-width="2"/><polyline points="12 7.5 12 12 15.5 14" fill="none" stroke="#6ee7b7" stroke-width="2.1" stroke-linecap="round" stroke-linejoin="round"/></svg>)SVG"},
        // Indigo/violet stacked PDF layers
        {"combine", R"SVG(<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24"><polygon points="12 2.5 2.5 7.5 12 12.5 21.5 7.5 12 2.5" fill="#a78bfa" fill-opacity="0.45" stroke="#c4b5fd" stroke-width="1.8" stroke-linejoin="round"/><polyline points="2.5 12.5 12 17.5 21.5 12.5" fill="none" stroke="#a78bfa" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"/><polyline points="2.5 17 12 22 21.5 17" fill="none" stroke="#8b5cf6" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"/></svg>)SVG"},
        // Rose/pink study headphones
        {"music", R"SVG(<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24"><path d="M4 15v-3a8 8 0 0 1 16 0v3" fill="none" stroke="#f472b6" stroke-width="2" stroke-linecap="round"/><rect x="3" y="13.5" width="4" height="6.5" rx="1.8" fill="#ec4899" fill-opacity="0.55" stroke="#f9a8d4" stroke-width="1.6"/><rect x="17" y="13.5" width="4" height="6.5" rx="1.8" fill="#ec4899" fill-opacity="0.55" stroke="#f9a8d4" stroke-width="1.6"/></svg>)SVG"},
        // Electric-blue search magnifier
        {"search", R"SVG(<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24"><circle cx="10.5" cy="10.5" r="6.5" fill="#3b82f6" fill-opacity="0.24" stroke="#60a5fa" stroke-width="2.1"/><line x1="20.5" y1="20.5" x2="15.5" y2="15.5" stroke="#93c5fd" stroke-width="2.4" stroke-linecap="round"/></svg>)SVG"},
        // Warm gold hover-zoom loupe (+)
        {"loupe", R"SVG(<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24"><circle cx="10.5" cy="10.5" r="6.5" fill="#f59e0b" fill-opacity="0.24" stroke="#fbbf24" stroke-width="2"/><line x1="10.5" y1="7.5" x2="10.5" y2="13.5" stroke="#fde68a" stroke-width="2" stroke-linecap="round"/><line x1="7.5" y1="10.5" x2="13.5" y2="10.5" stroke="#fde68a" stroke-width="2" stroke-linecap="round"/><line x1="20.5" y1="20.5" x2="15.5" y2="15.5" stroke="#fbbf24" stroke-width="2.4" stroke-linecap="round"/></svg>)SVG"},
        // Emerald play, amber pause, sky-blue plus, coral close
        {"play", R"SVG(<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24"><polygon points="6,4 20,12 6,20" fill="#34d399"/></svg>)SVG"},
        {"pause", R"SVG(<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24"><rect x="6" y="4" width="4.2" height="16" rx="1.2" fill="#fbbf24"/><rect x="13.8" y="4" width="4.2" height="16" rx="1.2" fill="#fbbf24"/></svg>)SVG"},
        {"plus", R"SVG(<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24" fill="none" stroke="#38bdf8" stroke-width="2.4" stroke-linecap="round"><line x1="12" y1="5" x2="12" y2="19"/><line x1="5" y1="12" x2="19" y2="12"/></svg>)SVG"},
        {"close", R"SVG(<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24" fill="none" stroke="#f87171" stroke-width="2.4" stroke-linecap="round"><line x1="6" y1="6" x2="18" y2="18"/><line x1="18" y1="6" x2="6" y2="18"/></svg>)SVG"},
        // App PDF badge
        {"app-pdf", R"SVG(<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 64 64"><defs><linearGradient id="p" x1="0" y1="0" x2="1" y2="1"><stop offset="0%" stop-color="#ff6b6b"/><stop offset="100%" stop-color="#dc2626"/></linearGradient></defs><rect x="4" y="4" width="56" height="56" rx="16" fill="url(#p)"/><path d="M20 14h16l10 10v24a4 4 0 0 1-4 4H20a4 4 0 0 1-4-4V18a4 4 0 0 1 4-4z" fill="#ffffff" fill-opacity="0.94"/><rect x="20" y="34" width="24" height="11" rx="3" fill="#dc2626"/><line x1="22" y1="22" x2="34" y2="22" stroke="#94a3b8" stroke-width="2.5" stroke-linecap="round"/><line x1="22" y1="28" x2="40" y2="28" stroke="#94a3b8" stroke-width="2.5" stroke-linecap="round"/></svg>)SVG"}
    };

    QByteArray data = kSvg.value(name);
    if (data.isEmpty()) return {};
    if (tint.isValid()) {
        data.replace("currentColor", tint.name().toUtf8());
    }
    QPixmap pm(px, px);
    pm.fill(Qt::transparent);
    QSvgRenderer r(data);
    QPainter p(&pm);
    p.setRenderHint(QPainter::Antialiasing, true);
    r.render(&p);
    return QIcon(pm);
}

QPalette RefractionTheme::palette() const {
    QPalette pal;
    const QColor altBase = isLight ? QColor("#efe9e0") : QColor("#18202c");
    const QColor hlText = isLight ? QColor("#ffffff") : QColor("#0b1016");

    pal.setColor(QPalette::Window, panel);
    pal.setColor(QPalette::WindowText, fg);
    pal.setColor(QPalette::Base, bg);
    pal.setColor(QPalette::AlternateBase, altBase);
    pal.setColor(QPalette::ToolTipBase, surface);
    pal.setColor(QPalette::ToolTipText, fg);
    pal.setColor(QPalette::Text, fg);
    pal.setColor(QPalette::Button, surface);
    pal.setColor(QPalette::ButtonText, fg);
    pal.setColor(QPalette::BrightText, Qt::white);
    pal.setColor(QPalette::Link, accent);
    pal.setColor(QPalette::Highlight, accent);
    pal.setColor(QPalette::HighlightedText, hlText);
    pal.setColor(QPalette::PlaceholderText, sub);
    pal.setColor(QPalette::Disabled, QPalette::Text, sub);
    pal.setColor(QPalette::Disabled, QPalette::ButtonText, sub);
    pal.setColor(QPalette::Disabled, QPalette::WindowText, sub);
    return pal;
}

QString RefractionTheme::appStyleSheet() const {
    const QString accSoft = QString("rgba(%1,%2,%3,0.22)").arg(accent.red()).arg(accent.green()).arg(accent.blue());
    const QString accMed  = QString("rgba(%1,%2,%3,0.36)").arg(accent.red()).arg(accent.green()).arg(accent.blue());
    const QString hov     = isLight ? "rgba(30,41,59,0.08)" : "rgba(240,244,248,0.09)";
    const QString altRow  = isLight ? "#efe9e0" : "#18202c";

    return QString(R"QSS(
        QMainWindow, QDialog, QFileDialog, QMessageBox, QInputDialog { background-color: %2; color: %4; font-family: "Inter", sans-serif; }
        QLabel { background: transparent; color: %4; }
        QWidget#LeftPanel { background-color: %2; border-right: 1px solid %6; }
        QWidget#NavigationPanel { background-color: %2; border-right: 1px solid %6; }
        QWidget#SearchBar, QWidget#CombineFilesWidget { background-color: %3; color: %4; border: 1px solid %6; border-radius: 10px; }
        QLabel#TitleLabel { font-size: 18px; font-weight: 600; color: %4; }
        QSplitter::handle { background-color: %6; }
        QTabWidget::pane { border: none; background-color: %1; }
        QTabBar { background-color: %2; }
        QTabBar::tab { background-color: %2; color: %5; padding: 6px 12px; margin-right: 1px; border: none; border-bottom: 2px solid transparent; min-width: 100px; max-width: 220px; font-size: 12px; }
        QTabBar::tab:hover { background-color: %8; color: %4; }
        QTabBar::tab:selected { background-color: %1; color: %4; border-bottom: 2px solid %7; font-weight: 600; }
        QPushButton, QToolButton { background-color: %3; color: %4; border: 1px solid %6; border-radius: 6px; padding: 5px 10px; }
        QPushButton:hover, QToolButton:hover { background-color: %8; }
        QPushButton#compactBtn { background-color: transparent; color: %4; border: 1px solid transparent; border-radius: 5px; padding: 0px; font-size: 11px; font-weight: 600; }
        QPushButton#compactBtn:hover { background-color: %8; }
        QPushButton#compactBtn:checked { background-color: %9; border: 1px solid %7; }
        QPushButton#iconButton { border: none; background: transparent; border-radius: 8px; padding: 4px; }
        QPushButton#iconButton:hover { background-color: %8; }
        QPushButton#iconButton:checked { background-color: %9; border: 1px solid %7; }
        QPushButton#iconButton:pressed { background-color: %10; }
        QLineEdit, QComboBox { background-color: %1; color: %4; border: 1px solid %6; border-radius: 6px; padding: 4px 8px; }
        QLineEdit:focus, QComboBox:focus { border: 1px solid %7; }
        QComboBox::drop-down { border: none; width: 20px; }
        QComboBox QAbstractItemView { background-color: %3; color: %4; border: 1px solid %6; selection-background-color: %9; selection-color: %4; }
        QCheckBox { spacing: 6px; color: %4; background: transparent; }
        QCheckBox::indicator { width: 15px; height: 15px; border: 1px solid %6; border-radius: 4px; background: %1; }
        QCheckBox::indicator:checked { background: %7; border: 1px solid %7; }
        QTableWidget, QListView, QTreeView, QTreeWidget { background-color: %1; alternate-background-color: %11; color: %4; border: 1px solid %6; gridline-color: %6; outline: none; }
        QTableWidget::item:selected, QListView::item:selected, QTreeView::item:selected, QTreeWidget::item:selected { background-color: %9; color: %4; }
        QListView::item:hover, QTreeView::item:hover, QTreeWidget::item:hover { background-color: %8; }
        QHeaderView::section { background-color: %2; color: %5; border: none; border-bottom: 1px solid %6; padding: 5px; }
        QProgressBar { background-color: %2; color: %4; border: none; border-top: 1px solid %6; text-align: center; font-family: "JetBrains Mono", monospace; font-size: 11px; }
        QProgressBar::chunk { background-color: %9; }
        QMenu { background-color: %3; color: %4; border: 1px solid %6; border-radius: 8px; padding: 4px; }
        QMenu::item { padding: 5px 16px; border-radius: 5px; }
        QMenu::item:selected { background-color: %9; }
        QMenu::item:disabled { color: %5; }
        QToolTip { background-color: %3; color: %4; border: 1px solid %6; padding: 4px 6px; border-radius: 5px; }
        QScrollBar:vertical { background: %1; width: 8px; border: none; }
        QScrollBar::handle:vertical { background: %6; min-height: 28px; border-radius: 4px; }
        QScrollBar:horizontal { background: %1; height: 8px; border: none; }
        QScrollBar::handle:horizontal { background: %6; min-width: 28px; border-radius: 4px; }
        QScrollBar::add-line, QScrollBar::sub-line { width: 0px; height: 0px; }
    )QSS").arg(bg.name(), panel.name(), surface.name(), fg.name(), sub.name(), border.name(),
               accent.name(), hov, accSoft, accMed, altRow);
}
