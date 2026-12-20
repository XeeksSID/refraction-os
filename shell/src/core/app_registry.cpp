#include "core/app_registry.hpp"
#include "core/wayfire_ipc.hpp"
#include <QDir>
#include <QFile>
#include <QFileInfo>
#include <QProcess>
#include <QRegularExpression>
#include <QTextStream>
#include <QUrl>

AppRegistry::AppRegistry(WayfireIpcClient* wayfire, QObject* parent)
    : QObject(parent), wayfire_(wayfire) {
    const QString ico = QStringLiteral("/usr/share/refraction/icons");
    const QString pdfBin = QFileInfo::exists(QStringLiteral("/usr/local/bin/refraction-pdf"))
        ? QStringLiteral("/usr/local/bin/refraction-pdf")
        : (QFileInfo::exists(QStringLiteral("/usr/bin/sumatrapdf"))
            ? QStringLiteral("/usr/bin/sumatrapdf")
            : QStringLiteral("evince"));

    pinned_ = {
        {"start", "Start", "/usr/local/bin/refraction-launcher", {}, ico + "/start.svg", true},
        {"brave", "Brave", "/usr/local/bin/refraction-brave", {}, ico + "/brave.png", false},
        {"edge", "Microsoft Edge", "/usr/local/bin/refraction-edge", {}, ico + "/edge.png", false},
        {"gemini", "Gemini", "/usr/local/bin/refraction-gemini", {}, ico + "/gemini.svg", false},
        {"pdf", "PDF Reader", pdfBin, {}, ico + "/pdf.svg", false},
        {"vlc", "VLC Media Player", "vlc", {}, ico + "/video.svg", false},
        {"thunar", "Files", "/usr/local/bin/refraction-files", {}, ico + "/files.svg", false},
        {"refraction-studio", "Refraction Studio", "/usr/local/bin/refraction-studio", {}, ico + "/studio.svg", false}
    };

    builtinIcons_ = {
        {"foot", "utilities-terminal"},
        {"refraction-update", "system-software-update"},
        {"refraction-wifi", "network-wireless"},
        {"refraction-bluetooth", "bluetooth-active"},
        {"refraction-sysmon", "utilities-system-monitor"},
        {"pavucontrol", "audio-volume-high"}
    };

    indexDesktopFiles();

    if (wayfire_) {
        connect(wayfire_, &WayfireIpcClient::viewsChanged, this, &AppRegistry::rebuildDockItems);
    }
    rebuildDockItems();
}

QStringList AppRegistry::splitExecCommand(const QString& execRaw) {
    static const QRegularExpression fieldCodes(QStringLiteral("%[fFuUdDnNickvm]"));
    QString cleaned = execRaw;
    cleaned.remove(fieldCodes);
    cleaned = cleaned.trimmed();

    QStringList out;
    QString cur;
    bool inSingle = false;
    bool inDouble = false;
    for (int i = 0; i < cleaned.size(); ++i) {
        const QChar c = cleaned[i];
        if (c == '\'' && !inDouble) {
            inSingle = !inSingle;
        } else if (c == '"' && !inSingle) {
            inDouble = !inDouble;
        } else if (c.isSpace() && !inSingle && !inDouble) {
            if (!cur.isEmpty()) {
                out.push_back(cur);
                cur.clear();
            }
        } else {
            cur.push_back(c);
        }
    }
    if (!cur.isEmpty()) out.push_back(cur);
    return out;
}

void AppRegistry::indexDesktopFiles() {
    desktopMeta_.clear();
    const QStringList dirs = {
        QDir::homePath() + "/.local/share/applications",
        QStringLiteral("/usr/local/share/applications"),
        QStringLiteral("/usr/share/applications")
    };

    for (const QString& d : dirs) {
        QDir dir(d);
        if (!dir.exists()) continue;
        const auto files = dir.entryList(QStringList{"*.desktop"}, QDir::Files);
        for (const QString& fn : files) {
            QFile f(dir.absoluteFilePath(fn));
            if (!f.open(QIODevice::ReadOnly | QIODevice::Text)) continue;

            QTextStream in(&f);
            bool inEntry = false;
            QString name, icon, execRaw, wmClass;
            while (!in.atEnd()) {
                const QString line = in.readLine().trimmed();
                if (line.isEmpty() || line.startsWith('#')) continue;
                if (line.startsWith('[')) {
                    inEntry = (line == QStringLiteral("[Desktop Entry]"));
                    continue;
                }
                if (!inEntry) continue;
                const int eq = line.indexOf('=');
                if (eq <= 0) continue;
                const QString k = line.left(eq).trimmed();
                const QString v = line.mid(eq + 1).trimmed();
                if (k == "Name" && name.isEmpty()) name = v;
                else if (k == "Icon" && icon.isEmpty()) icon = v;
                else if (k == "Exec" && execRaw.isEmpty()) execRaw = v;
                else if (k == "StartupWMClass" && wmClass.isEmpty()) wmClass = v.toLower();
            }

            const QString stem = QFileInfo(fn).completeBaseName().toLower();
            const QStringList parts = splitExecCommand(execRaw);
            DesktopMeta meta;
            meta.name = name.isEmpty() ? stem : name;
            meta.icon = icon;
            if (!parts.isEmpty()) {
                meta.program = parts.first();
                meta.args = parts.mid(1);
            }

            const QStringList keys = {
                stem,
                stem.section('.', -1),
                wmClass,
                name.toLower()
            };
            for (const QString& k : keys) {
                if (!k.isEmpty() && !desktopMeta_.contains(k)) {
                    desktopMeta_.insert(k, meta);
                }
            }
        }
    }
}

QString AppRegistry::matchPinnedKey(const QString& appId, const QString& title) const {
    const QString a = appId.toLower();
    const QString t = title.toLower();

    // Strict Gemini match so normal Brave tabs containing "gemini" never hijack the Gemini icon
    if (a.contains(QStringLiteral("refraction-gemini")) || a == QStringLiteral("gemini")) return QStringLiteral("gemini");
    if (a.contains(QStringLiteral("brave"))) return QStringLiteral("brave");
    if (a.contains(QStringLiteral("edge")) || a.contains(QStringLiteral("msedge"))) return QStringLiteral("edge");
    if (a.contains(QStringLiteral("sumatrapdf")) || a.contains(QStringLiteral("evince")) ||
        t.contains(QStringLiteral("sumatrapdf")) || t.contains(QStringLiteral("document viewer"))) {
        return QStringLiteral("pdf");
    }
    if (a.contains(QStringLiteral("vlc"))) return QStringLiteral("vlc");
    if (a.contains(QStringLiteral("thunar"))) return QStringLiteral("thunar");
    if (a.contains(QStringLiteral("refraction-studio")) || t.contains(QStringLiteral("refraction studio"))) {
        return QStringLiteral("refraction-studio");
    }
    return {};
}

QString AppRegistry::normalizeAppKey(const QString& appId, const QString& title) const {
    const QString a = appId.trimmed().toLower();
    const QString t = title.trimmed().toLower();
    if (a.contains(QStringLiteral("refraction-update")) || t.contains(QStringLiteral("refraction update"))) return QStringLiteral("refraction-update");
    if (a.contains(QStringLiteral("refraction-wifi")) || t == QStringLiteral("wi-fi networks")) return QStringLiteral("refraction-wifi");
    if (a.contains(QStringLiteral("refraction-bluetooth")) || t == QStringLiteral("bluetooth")) return QStringLiteral("refraction-bluetooth");
    if (a.contains(QStringLiteral("refraction-sysmon")) || t == QStringLiteral("task manager")) return QStringLiteral("refraction-sysmon");
    if (!a.isEmpty()) return a.section('.', -1);
    return (t.isEmpty() ? QStringLiteral("app") : t).left(24);
}

QString AppRegistry::resolveIconRef(const QString& explicitIcon, const QString& appKey) const {
    if (!explicitIcon.isEmpty()) return explicitIcon;
    if (builtinIcons_.contains(appKey)) return builtinIcons_.value(appKey);
    if (desktopMeta_.contains(appKey) && !desktopMeta_.value(appKey).icon.isEmpty()) {
        return desktopMeta_.value(appKey).icon;
    }
    return appKey.isEmpty() ? QStringLiteral("application-x-executable") : appKey;
}

void AppRegistry::rebuildDockItems() {
    const QVariantList views = wayfire_ ? wayfire_->views() : QVariantList{};

    QHash<QString, QVariantList> pinnedViews;
    QHash<QString, QVariantList> dynGroups;
    QStringList dynOrder;

    for (const QVariant& item : views) {
        const QVariantMap v = item.toMap();
        const QString appId = v.value(QStringLiteral("appId")).toString();
        const QString title = v.value(QStringLiteral("title")).toString();
        const QString pkey = matchPinnedKey(appId, title);
        if (!pkey.isEmpty()) {
            pinnedViews[pkey].push_back(v);
        } else {
            const QString ukey = normalizeAppKey(appId, title);
            if (!dynGroups.contains(ukey)) dynOrder.push_back(ukey);
            dynGroups[ukey].push_back(v);
        }
    }

    QVariantList result;
    result.reserve(static_cast<qsizetype>(pinned_.size()) + dynOrder.size());

    for (const auto& p : pinned_) {
        const QVariantList vs = pinnedViews.value(p.key);
        const bool isOpen = !vs.isEmpty();
        bool isActive = false;
        bool allMin = isOpen;
        QString tip = p.name;

        for (const QVariant& vv : vs) {
            const auto vm = vv.toMap();
            const bool min = vm.value(QStringLiteral("minimized")).toBool();
            if (!min) allMin = false;
            if (vm.value(QStringLiteral("activated")).toBool() && !min) {
                isActive = true;
                const QString t = vm.value(QStringLiteral("title")).toString().trimmed();
                if (!t.isEmpty() && t.size() <= 34) tip = t;
            }
        }
        if (isOpen && tip == p.name && vs.size() > 1) {
            tip = QString("%1 (%2)").arg(p.name).arg(vs.size());
        }

        QVariantMap m;
        m["key"] = p.key;
        m["name"] = p.name;
        m["tip"] = tip;
        m["icon"] = resolveIconRef(p.icon, p.key);
        m["pinned"] = true;
        m["isStart"] = p.isStart;
        m["hasCmd"] = !p.program.isEmpty();
        m["program"] = p.program;
        m["args"] = p.args;
        m["open"] = isOpen;
        m["active"] = isActive;
        m["minimized"] = allMin;
        m["views"] = vs;
        result.push_back(m);
    }

    for (const QString& ukey : dynOrder) {
        const QVariantList vs = dynGroups.value(ukey);
        const DesktopMeta meta = desktopMeta_.value(ukey);
        const QVariantMap firstV = vs.first().toMap();

        QString appName = !meta.name.isEmpty()
            ? meta.name
            : firstV.value(QStringLiteral("title")).toString().left(24);
        if (appName.isEmpty()) appName = ukey;

        bool isActive = false;
        bool allMin = true;
        QString tip = appName;
        for (const QVariant& vv : vs) {
            const auto vm = vv.toMap();
            const bool min = vm.value(QStringLiteral("minimized")).toBool();
            if (!min) allMin = false;
            if (vm.value(QStringLiteral("activated")).toBool() && !min) {
                isActive = true;
                tip = vm.value(QStringLiteral("title")).toString().trimmed();
            }
        }
        if (tip.isEmpty()) tip = appName;
        if (tip.size() > 34) tip = tip.left(33) + QStringLiteral("…");

        QVariantMap m;
        m["key"] = QString("dyn:%1").arg(ukey);
        m["name"] = appName;
        m["tip"] = tip;
        m["icon"] = resolveIconRef(meta.icon, ukey);
        m["pinned"] = false;
        m["isStart"] = false;
        m["hasCmd"] = !meta.program.isEmpty();
        m["program"] = meta.program;
        m["args"] = meta.args;
        m["open"] = true;
        m["active"] = isActive;
        m["minimized"] = allMin;
        m["views"] = vs;
        result.push_back(m);
    }

    // Prevent QML Repeater churn & Dock wave resets when nothing changed
    if (result == dockItems_) return;

    dockItems_ = std::move(result);
    emit dockItemsChanged();
}

QVariantMap AppRegistry::findDockItem(const QString& key) const {
    for (const QVariant& it : dockItems_) {
        const QVariantMap m = it.toMap();
        if (m.value(QStringLiteral("key")).toString() == key) return m;
    }
    return {};
}

void AppRegistry::launchNewWindow(const QString& key) {
    const QVariantMap item = findDockItem(key);
    const QString prog = item.value(QStringLiteral("program")).toString();
    if (prog.isEmpty()) return;
    const QStringList args = item.value(QStringLiteral("args")).toStringList();
    QProcess::startDetached(prog, args);
}

void AppRegistry::activateItem(const QString& key) {
    const QVariantMap item = findDockItem(key);
    if (item.isEmpty()) return;

    if (item.value(QStringLiteral("isStart")).toBool()) {
        launchNewWindow(key);
        return;
    }

    const QVariantList views = item.value(QStringLiteral("views")).toList();
    if (views.isEmpty() || !wayfire_) {
        launchNewWindow(key);
        return;
    }

    int activeId = -1;
    for (const QVariant& vv : views) {
        const auto vm = vv.toMap();
        if (vm.value(QStringLiteral("activated")).toBool() && !vm.value(QStringLiteral("minimized")).toBool()) {
            activeId = vm.value(QStringLiteral("id"), -1).toInt();
            break;
        }
    }

    if (activeId >= 0) {
        if (views.size() > 1) {
            for (const QVariant& vv : views) {
                const auto vm = vv.toMap();
                const int vid = vm.value(QStringLiteral("id"), -1).toInt();
                if (vid >= 0 && vid != activeId) {
                    if (vm.value(QStringLiteral("minimized")).toBool()) wayfire_->setMinimized(vid, false);
                    wayfire_->focusView(vid);
                    return;
                }
            }
        }
        wayfire_->setMinimized(activeId, true);
        return;
    }

    int targetId = -1;
    bool targetMin = false;
    for (const QVariant& vv : views) {
        const auto vm = vv.toMap();
        if (!vm.value(QStringLiteral("minimized")).toBool()) {
            targetId = vm.value(QStringLiteral("id"), -1).toInt();
            targetMin = false;
            break;
        }
    }
    if (targetId < 0) {
        const auto vm = views.first().toMap();
        targetId = vm.value(QStringLiteral("id"), -1).toInt();
        targetMin = vm.value(QStringLiteral("minimized")).toBool();
    }
    if (targetId >= 0) {
        if (targetMin) wayfire_->setMinimized(targetId, false);
        wayfire_->focusView(targetId);
    }
}

void AppRegistry::toggleMinimizeItem(const QString& key) {
    if (!wayfire_) return;
    const QVariantMap item = findDockItem(key);
    const QVariantList views = item.value(QStringLiteral("views")).toList();
    if (views.isEmpty()) return;

    const bool allMin = item.value(QStringLiteral("minimized")).toBool();
    for (const QVariant& vv : views) {
        const int vid = vv.toMap().value(QStringLiteral("id"), -1).toInt();
        if (vid >= 0) {
            wayfire_->setMinimized(vid, !allMin);
            if (allMin) wayfire_->focusView(vid);
        }
    }
}

void AppRegistry::closeAllItem(const QString& key) {
    if (!wayfire_) return;
    const QVariantMap item = findDockItem(key);
    const QVariantList views = item.value(QStringLiteral("views")).toList();
    for (const QVariant& vv : views) {
        const int vid = vv.toMap().value(QStringLiteral("id"), -1).toInt();
        if (vid >= 0) wayfire_->closeView(vid);
    }
}

void AppRegistry::createDesktopFolder() {
    const QString desk = QDir::homePath() + QStringLiteral("/Desktop");
    QDir().mkpath(desk);
    QString target = desk + QStringLiteral("/New Folder");
    int idx = 1;
    while (QFileInfo::exists(target)) {
        ++idx;
        target = QString("%1/New Folder (%2)").arg(desk).arg(idx);
    }
    QDir().mkpath(target);
    QProcess::startDetached(QStringLiteral("/usr/local/bin/refraction-files"), {desk});
}

QString AppRegistry::encodeIcon(const QString& iconRef) const {
    return QString::fromUtf8(QUrl::toPercentEncoding(iconRef));
}
