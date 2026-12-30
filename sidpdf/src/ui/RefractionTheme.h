#pragma once

#include <QColor>
#include <QDir>
#include <QFile>
#include <QFileInfo>
#include <QFileSystemWatcher>
#include <QHash>
#include <QIcon>
#include <QJsonDocument>
#include <QJsonObject>
#include <QObject>
#include <QPainter>
#include <QPixmap>
#include <QSvgRenderer>
#include <QTimer>

class RefractionTheme : public QObject {
    Q_OBJECT
public:
    static RefractionTheme &instance() {
        static RefractionTheme inst;
        return inst;
    }

    bool isLight = false;
    QColor accent{"#73a9c6"};
    QColor bg{"#131922"};
    QColor panel{"#151b24"};
    QColor surface{"#1a222e"};
    QColor fg{"#e2e8f0"};
    QColor sub{"#94a3b8"};
    QColor border{"#263142"};

    QIcon icon(const QString &name, const QColor &tint = QColor(), int px = 32) const {
        const QColor c = tint.isValid() ? tint : fg;
        static const QHash<QString, QByteArray> kSvg = {
            {"open", R"(<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><path d="M4 20h16a2 2 0 0 0 2-2V8a2 2 0 0 0-2-2h-7.93a2 2 0 0 1-1.66-.9l-.82-1.2A2 2 0 0 0 7.93 3H4a2 2 0 0 0-2 2v13c0 1.1.9 2 2 2Z"/></svg>)"},
            {"sidebar", R"(<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><rect x="3" y="4" width="18" height="16" rx="2"/><line x1="9" y1="4" x2="9" y2="20"/></svg>)"},
            {"timer", R"(<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><line x1="10" y1="2" x2="14" y2="2"/><line x1="12" y1="14" x2="15" y2="11"/><circle cx="12" cy="14" r="8"/></svg>)"},
            {"stopwatch", R"(<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><circle cx="12" cy="12" r="9"/><polyline points="12 7 12 12 15.5 14"/></svg>)"},
            {"combine", R"(<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><polygon points="12 2 2 7 12 12 22 7 12 2"/><polyline points="2 12 12 17 22 12"/><polyline points="2 17 12 22 22 17"/></svg>)"},
            {"music", R"(<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><path d="M3 18v-6a9 9 0 0 1 18 0v6"/><path d="M21 19a2 2 0 0 1-2 2h-1a2 2 0 0 1-2-2v-3a2 2 0 0 1 2-2h3z"/><path d="M3 19a2 2 0 0 0 2 2h1a2 2 0 0 0 2-2v-3a2 2 0 0 0-2-2H3z"/></svg>)"},
            {"search", R"(<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><circle cx="11" cy="11" r="7"/><line x1="21" y1="21" x2="16.65" y2="16.65"/></svg>)"},
            {"loupe", R"(<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><circle cx="11" cy="11" r="7"/><line x1="21" y1="21" x2="16.65" y2="16.65"/><line x1="11" y1="8" x2="11" y2="14"/><line x1="8" y1="11" x2="14" y2="11"/></svg>)"},
            {"play", R"(<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24" fill="currentColor"><polygon points="6,4 20,12 6,20"/></svg>)"},
            {"pause", R"(<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24" fill="currentColor"><rect x="6" y="4" width="4" height="16" rx="1"/><rect x="14" y="4" width="4" height="16" rx="1"/></svg>)"},
            {"close", R"(<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.2" stroke-linecap="round"><line x1="6" y1="6" x2="18" y2="18"/><line x1="18" y1="6" x2="6" y2="18"/></svg>)"},
            {"plus", R"(<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.2" stroke-linecap="round"><line x1="12" y1="5" x2="12" y2="19"/><line x1="5" y1="12" x2="19" y2="12"/></svg>)"},
            {"app-pdf", R"SVG(<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 64 64"><defs><linearGradient id="p" x1="0" y1="0" x2="1" y2="1"><stop offset="0%" stop-color="#ff6b6b"/><stop offset="100%" stop-color="#dc2626"/></linearGradient></defs><rect x="4" y="4" width="56" height="56" rx="16" fill="url(#p)"/><path d="M20 14h16l10 10v24a4 4 0 0 1-4 4H20a4 4 0 0 1-4-4V18a4 4 0 0 1 4-4z" fill="#ffffff" fill-opacity="0.94"/><rect x="20" y="34" width="24" height="11" rx="3" fill="#dc2626"/><line x1="22" y1="22" x2="34" y2="22" stroke="#94a3b8" stroke-width="2.5" stroke-linecap="round"/><line x1="22" y1="28" x2="40" y2="28" stroke="#94a3b8" stroke-width="2.5" stroke-linecap="round"/></svg>)SVG"}
        };
        QByteArray data = kSvg.value(name);
        if (data.isEmpty()) return {};
        data.replace("currentColor", c.name().toUtf8());
        QPixmap pm(px, px);
        pm.fill(Qt::transparent);
        QSvgRenderer r(data);
        QPainter p(&pm);
        p.setRenderHint(QPainter::Antialiasing, true);
        r.render(&p);
        return QIcon(pm);
    }

    QString appStyleSheet() const {
        const QString accSoft = QString("rgba(%1,%2,%3,0.20)").arg(accent.red()).arg(accent.green()).arg(accent.blue());
        const QString accMed  = QString("rgba(%1,%2,%3,0.34)").arg(accent.red()).arg(accent.green()).arg(accent.blue());
        const QString hov     = isLight ? "rgba(30,41,59,0.08)" : "rgba(240,244,248,0.09)";
        return QString(R"(
            QMainWindow, QDialog, QMessageBox, QInputDialog { background-color: %1; color: %4; font-family: "Inter", sans-serif; }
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
            QPushButton { background-color: %3; color: %4; border: 1px solid %6; border-radius: 6px; padding: 5px 10px; }
            QPushButton:hover { background-color: %8; }
            QPushButton#compactBtn { background-color: transparent; color: %4; border: 1px solid transparent; border-radius: 5px; padding: 0px; font-size: 11px; font-weight: 600; }
            QPushButton#compactBtn:hover { background-color: %8; }
            QPushButton#compactBtn:checked { background-color: %9; border: 1px solid %7; }
            QPushButton#iconButton { border: none; background: transparent; border-radius: 8px; padding: 4px; }
            QPushButton#iconButton:hover { background-color: %8; }
            QPushButton#iconButton:checked { background-color: %9; border: 1px solid %7; }
            QPushButton#iconButton:pressed { background-color: %10; }
            QLineEdit { background-color: %1; color: %4; border: 1px solid %6; border-radius: 6px; padding: 4px 8px; }
            QLineEdit:focus { border: 1px solid %7; }
            QCheckBox { spacing: 6px; color: %4; background: transparent; }
            QCheckBox::indicator { width: 15px; height: 15px; border: 1px solid %6; border-radius: 4px; background: %1; }
            QCheckBox::indicator:checked { background: %7; border: 1px solid %7; }
            QTableWidget, QListView, QTreeWidget { background-color: %1; color: %4; border: 1px solid %6; gridline-color: %6; outline: none; }
            QTableWidget::item:selected, QListView::item:selected, QTreeWidget::item:selected { background-color: %9; color: %4; }
            QListView::item:hover, QTreeWidget::item:hover { background-color: %8; }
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
        )").arg(bg.name(), panel.name(), surface.name(), fg.name(), sub.name(), border.name(),
                accent.name(), hov, accSoft, accMed);
    }

signals:
    void changed();

private:
    RefractionTheme() {
        m_path = QDir::homePath() + "/.config/refraction/theme.json";
        connect(&m_watcher, &QFileSystemWatcher::fileChanged, this, [this]() {
            QTimer::singleShot(40, this, [this]() { ensureWatch(); reload(); });
        });
        connect(&m_watcher, &QFileSystemWatcher::directoryChanged, this, [this]() {
            ensureWatch(); reload();
        });
        ensureWatch();
        reload();
    }

    void ensureWatch() {
        QFileInfo fi(m_path);
        const QString dir = fi.absolutePath();
        if (QDir(dir).exists() && !m_watcher.directories().contains(dir)) m_watcher.addPath(dir);
        if (fi.exists() && !m_watcher.files().contains(m_path)) m_watcher.addPath(m_path);
    }

    void reload() {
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
            bg = QColor("#f4efe8"); panel = QColor("#ebe4da"); surface = QColor("#faf6f0");
            fg = QColor("#1e293b"); sub = QColor("#64748b"); border = QColor("#d5ccc0");
        } else {
            bg = QColor("#131922"); panel = QColor("#151b24"); surface = QColor("#1a222e");
            fg = QColor("#e2e8f0"); sub = QColor("#94a3b8"); border = QColor("#263142");
        }
        emit changed();
    }

    QString m_path;
    QFileSystemWatcher m_watcher;
};
