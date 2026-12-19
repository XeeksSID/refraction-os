#include "core/launcher_backend.hpp"
#include "core/wayfire_ipc.hpp"
#include <QClipboard>
#include <QDir>
#include <QFile>
#include <QFileInfo>
#include <QGuiApplication>
#include <QMetaObject>
#include <QPointer>
#include <QProcess>
#include <QRegularExpression>
#include <QSet>
#include <QTextStream>
#include <QThread>
#include <QUrl>
#include <cctype>
#include <cmath>
#include <pwd.h>
#include <string>
#include <unistd.h>

namespace {

// Pure C++20 recursive-descent math parser for Spotlight (zero eval, sub-ms)
class MathParser {
public:
    explicit MathParser(const std::string& input) : s_(input), pos_(0) {}

    bool parse(double& out) {
        skipWs();
        if (pos_ >= s_.size()) return false;
        out = parseExpr();
        skipWs();
        return ok_ && pos_ == s_.size() && std::isfinite(out);
    }

private:
    void skipWs() {
        while (pos_ < s_.size() && std::isspace(static_cast<unsigned char>(s_[pos_]))) ++pos_;
    }

    bool consume(char c) {
        skipWs();
        if (pos_ < s_.size() && s_[pos_] == c) {
            ++pos_;
            return true;
        }
        return false;
    }

    double parseExpr() {
        double v = parseTerm();
        while (ok_) {
            if (consume('+')) v += parseTerm();
            else if (consume('-')) v -= parseTerm();
            else break;
        }
        return v;
    }

    double parseTerm() {
        double v = parsePower();
        while (ok_) {
            if (consume('*')) v *= parsePower();
            else if (consume('/')) {
                double d = parsePower();
                if (std::fabs(d) < 1e-15) { ok_ = false; return 0.0; }
                v /= d;
            } else if (consume('%')) {
                double d = parsePower();
                if (std::fabs(d) < 1e-15) { ok_ = false; return 0.0; }
                v = std::fmod(v, d);
            } else {
                break;
            }
        }
        return v;
    }

    double parsePower() {
        double base = parseUnary();
        if (ok_ && consume('^')) {
            double exp = parsePower();
            base = std::pow(base, exp);
        }
        return base;
    }

    double parseUnary() {
        if (consume('+')) return parseUnary();
        if (consume('-')) return -parseUnary();
        return parsePrimary();
    }

    double parsePrimary() {
        skipWs();
        if (consume('(')) {
            double v = parseExpr();
            if (!consume(')')) { ok_ = false; return 0.0; }
            return v;
        }
        if (pos_ < s_.size() && (std::isdigit(static_cast<unsigned char>(s_[pos_])) || s_[pos_] == '.')) {
            size_t start = pos_;
            bool dot = false;
            while (pos_ < s_.size() && (std::isdigit(static_cast<unsigned char>(s_[pos_])) || (!dot && s_[pos_] == '.'))) {
                if (s_[pos_] == '.') dot = true;
                ++pos_;
            }
            try {
                return std::stod(s_.substr(start, pos_ - start));
            } catch (...) {
                ok_ = false;
                return 0.0;
            }
        }
        if (pos_ < s_.size() && std::isalpha(static_cast<unsigned char>(s_[pos_]))) {
            size_t start = pos_;
            while (pos_ < s_.size() && std::isalpha(static_cast<unsigned char>(s_[pos_]))) ++pos_;
            std::string fn = s_.substr(start, pos_ - start);
            for (char& ch : fn) ch = static_cast<char>(std::tolower(static_cast<unsigned char>(ch)));
            if (fn == "pi") return 3.14159265358979323846;
            if (fn == "e") return 2.71828182845904523536;
            if (!consume('(')) { ok_ = false; return 0.0; }
            double arg = parseExpr();
            if (!consume(')')) { ok_ = false; return 0.0; }
            constexpr double kDegToRad = 3.14159265358979323846 / 180.0;
            if (fn == "sqrt") { if (arg < 0.0) { ok_ = false; return 0.0; } return std::sqrt(arg); }
            if (fn == "abs") return std::fabs(arg);
            if (fn == "sin") return std::sin(arg * kDegToRad);
            if (fn == "cos") return std::cos(arg * kDegToRad);
            if (fn == "tan") return std::tan(arg * kDegToRad);
            if (fn == "log") { if (arg <= 0.0) { ok_ = false; return 0.0; } return std::log10(arg); }
            if (fn == "ln") { if (arg <= 0.0) { ok_ = false; return 0.0; } return std::log(arg); }
            ok_ = false;
            return 0.0;
        }
        ok_ = false;
        return 0.0;
    }

    const std::string& s_;
    size_t pos_;
    bool ok_ = true;
};

void scanDirBounded(const QString& rootLabel, const QString& dirPath, int depth, int maxDepth, int maxFiles,
                    std::vector<QPair<QString, QPair<QString, QString>>>& out) {
    if (depth > maxDepth || static_cast<int>(out.size()) >= maxFiles) return;
    QDir dir(dirPath);
    if (!dir.exists()) return;

    const auto entries = dir.entryInfoList(QDir::Files | QDir::Dirs | QDir::NoDotAndDotDot, QDir::Name);
    for (const QFileInfo& fi : entries) {
        if (static_cast<int>(out.size()) >= maxFiles) return;
        const QString name = fi.fileName();
        if (name.startsWith('.') || name == QStringLiteral("node_modules") || name == QStringLiteral("__pycache__")) continue;
        if (fi.isFile()) {
            out.push_back({name, {fi.absoluteFilePath(), rootLabel}});
        } else if (fi.isDir() && !fi.isSymLink() && depth < maxDepth) {
            scanDirBounded(rootLabel + "/" + name, fi.absoluteFilePath(), depth + 1, maxDepth, maxFiles, out);
        }
    }
}

} // namespace

LauncherBackend::LauncherBackend(WayfireIpcClient* wayfire, QObject* parent)
    : QObject(parent), wayfire_(wayfire) {
    if (auto* pw = ::getpwuid(::getuid())) {
        QString gecos = QString::fromUtf8(pw->pw_gecos ? pw->pw_gecos : "").section(',', 0, 0).trimmed();
        QString uname = QString::fromUtf8(pw->pw_name ? pw->pw_name : "User");
        if (!uname.isEmpty()) uname[0] = uname[0].toUpper();
        displayName_ = gecos.isEmpty() ? uname : gecos;
    } else {
        displayName_ = QStringLiteral("User");
    }
    loadDesktopApps();
}

QStringList LauncherBackend::splitExec(const QString& execRaw) {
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
        if (c == '\'' && !inDouble) inSingle = !inSingle;
        else if (c == '"' && !inSingle) inDouble = !inDouble;
        else if (c.isSpace() && !inSingle && !inDouble) {
            if (!cur.isEmpty()) { out.push_back(cur); cur.clear(); }
        } else {
            cur.push_back(c);
        }
    }
    if (!cur.isEmpty()) out.push_back(cur);
    return out;
}

void LauncherBackend::loadDesktopApps() {
    apps_.clear();
    const QString ico = QStringLiteral("/usr/share/refraction/icons");
    const bool hasSumatra = QFileInfo::exists(QStringLiteral("/usr/bin/sumatrapdf"));

    // 1. Curated featured study & system suite (always shown in Start Menu grid)
    apps_ = {
        {"brave", "Brave", ico + "/brave.png", false, "/usr/local/bin/refraction-brave", {}, "brave", "browser web internet", true},
        {"edge", "Microsoft Edge", ico + "/edge.png", false, "/usr/local/bin/refraction-edge", {}, "edge", "browser rewards web", true},
        {"gemini", "Gemini", ico + "/gemini.svg", false, "/usr/local/bin/refraction-gemini", {}, "gemini", "ai chat study assistant", true},
        {"pdf", hasSumatra ? "SumatraPDF" : "PDF Reader", ico + "/pdf.svg", false,
         hasSumatra ? "/usr/bin/sumatrapdf" : "evince", {}, "pdf", "pdf ebook notes ncert", true},
        {"vlc", "VLC Player", ico + "/video.svg", false, "vlc", {}, "vlc", "video lecture media player", true},
        {"files", "Files", ico + "/files.svg", false, "/usr/local/bin/refraction-files", {}, "thunar", "explorer folder thunar", true},
        {"studio", "Refraction Studio", ico + "/studio.svg", false, "/usr/local/bin/refraction-studio", {}, "refraction-studio", "theme wallpaper personalize settings", true},
        {"terminal", "Terminal", "utilities-terminal", false, "foot", {}, "foot", "shell bash console", true},
        {"updates", "Updates", "system-software-update", false, "/usr/local/bin/refraction-update", {}, "refraction-update", "ota patch upgrade", true},
        {"wifi", "Wi-Fi", "network-wireless", false, "/usr/local/bin/refraction-wifi", {}, "refraction-wifi", "network internet", true},
        {"bluetooth", "Bluetooth", "bluetooth-active", false, "/usr/local/bin/refraction-bluetooth", {}, "refraction-bluetooth", "earbuds audio pair", true},
        {"sysmon", "Task Manager", "utilities-system-monitor", false, "/usr/local/bin/refraction-sysmon", {}, "refraction-sysmon", "cpu ram kill process monitor", true},
        {"clipboard", "Clipboard", "clipboard", true, "/usr/local/bin/refraction-clipboard", {}, "", "copy paste history win+v", true},
        {"snip", "Snip Screen", "camera", true, "bash", {"-c", "sleep 0.2 && /usr/local/bin/refraction-screenshot area"}, "", "screenshot capture area", true}
    };

    QSet<QString> seenNames;
    for (const auto& a : apps_) seenNames.insert(a.name.toLower());

    const QSet<QString> skipStems = {
        "foot-server", "footclient", "brave-browser", "microsoft-edge", "evince", "org.gnome.evince",
        "sumatrapdf", "vlc", "thunar", "thunar-bulk-rename", "thunar-settings", "thunar-volman-settings",
        "uxterm", "xterm", "nm-connection-editor", "blueman-adapters", "blueman-manager",
        "refraction-studio", "refraction-update", "refraction-wifi", "refraction-bluetooth"
    };

    const QStringList dirs = {
        QDir::homePath() + "/.local/share/applications",
        QStringLiteral("/usr/local/share/applications"),
        QStringLiteral("/usr/share/applications")
    };

    for (const QString& d : dirs) {
        QDir dir(d);
        if (!dir.exists()) continue;
        const auto files = dir.entryList(QStringList{"*.desktop"}, QDir::Files, QDir::Name);
        for (const QString& fn : files) {
            const QString stem = QFileInfo(fn).completeBaseName().toLower();
            if (skipStems.contains(stem)) continue;

            QFile f(dir.absoluteFilePath(fn));
            if (!f.open(QIODevice::ReadOnly | QIODevice::Text)) continue;

            QTextStream in(&f);
            bool inEntry = false;
            bool noDisplay = false;
            bool terminal = false;
            QString name, icon, execRaw, type, keywords;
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
                if (k == "Type") type = v;
                else if (k == "NoDisplay" && v.compare("true", Qt::CaseInsensitive) == 0) noDisplay = true;
                else if (k == "Hidden" && v.compare("true", Qt::CaseInsensitive) == 0) noDisplay = true;
                else if (k == "Terminal" && v.compare("true", Qt::CaseInsensitive) == 0) terminal = true;
                else if (k == "Name" && name.isEmpty()) name = v;
                else if (k == "Icon" && icon.isEmpty()) icon = v;
                else if (k == "Exec" && execRaw.isEmpty()) execRaw = v;
                else if (k == "Keywords" && keywords.isEmpty()) keywords = v;
            }

            if (noDisplay || terminal || type != QStringLiteral("Application") || name.isEmpty() || execRaw.isEmpty()) continue;
            if (seenNames.contains(name.toLower())) continue;

            const QStringList parts = splitExec(execRaw);
            if (parts.isEmpty()) continue;

            seenNames.insert(name.toLower());
            apps_.push_back(AppEntry{
                stem,
                name,
                icon.isEmpty() ? QStringLiteral("application-x-executable") : icon,
                false,
                parts.first(),
                parts.mid(1),
                stem,
                keywords.toLower(),
                false
            });
        }
    }
    appCacheTimer_.restart();
}

void LauncherBackend::refreshAppsIfStale() {
    if (!appCacheTimer_.isValid() || appCacheTimer_.elapsed() > 300000) {
        loadDesktopApps();
    }
}

bool LauncherBackend::evaluateMath(const QString& expr, QString& outFormatted) {
    QString s = expr.trimmed();
    if (s.startsWith('=')) s = s.mid(1).trimmed();
    if (s.size() < 2) return false;

    bool hasOpOrFn = false;
    bool hasDigit = false;
    for (const QChar c : s) {
        if (c.isDigit()) hasDigit = true;
        if (c == '+' || c == '-' || c == '*' || c == '/' || c == '^' || c == '(' || c == '%') hasOpOrFn = true;
    }
    if (!hasDigit || !hasOpOrFn) return false;

    MathParser parser(s.toStdString());
    double res = 0.0;
    if (!parser.parse(res)) return false;

    if (std::fabs(res - std::round(res)) < 1e-10 && std::fabs(res) < 1e14) {
        outFormatted = QString::number(static_cast<long long>(std::llround(res)));
    } else {
        outFormatted = QString::number(res, 'g', 10);
    }
    return true;
}

void LauncherBackend::ensureFileIndexAsync() {
    if (fileIndexBuilding_.load()) return;
    if (fileIndexTimer_.isValid() && fileIndexTimer_.elapsed() < 600000 && !fileIndex_.empty()) return;

    fileIndexBuilding_.store(true);
    QPointer<LauncherBackend> self(this);
    const QString home = QDir::homePath();

    QThread* th = QThread::create([self, home]() {
        std::vector<QPair<QString, QPair<QString, QString>>> raw;
        raw.reserve(1500);
        const QList<QPair<QString, QString>> roots = {
            {"Data", home + "/Data"},
            {"Documents", home + "/Documents"},
            {"Downloads", home + "/Downloads"},
            {"Desktop", home + "/Desktop"}
        };
        for (const auto& r : roots) {
            scanDirBounded(r.first, r.second, 0, 3, 1500, raw);
        }

        std::vector<FileEntry> built;
        built.reserve(raw.size());
        for (const auto& item : raw) {
            built.push_back(FileEntry{
                item.first,
                item.first.toLower(),
                item.second.first,
                item.second.second
            });
        }

        if (!self) return;
        QMetaObject::invokeMethod(self, [self, moved = std::move(built)]() mutable {
            if (!self) return;
            self->fileIndex_ = std::move(moved);
            self->fileIndexTimer_.restart();
            self->fileIndexBuilding_.store(false);
            self->fileIndexVersion_ += 1;
            emit self->fileIndexChanged();
        }, Qt::QueuedConnection);
    });
    connect(th, &QThread::finished, th, &QObject::deleteLater);
    th->start();
}

QVariantList LauncherBackend::searchStartApps(const QString& query) {
    refreshAppsIfStale();
    const QString q = query.trimmed().toLower();
    QVariantList out;

    if (q.isEmpty()) {
        for (const auto& a : apps_) {
            if (!a.featured) continue;
            QVariantMap m;
            m["kind"] = "app";
            m["title"] = a.name;
            m["subtitle"] = "";
            m["icon"] = a.icon;
            m["isSvg"] = a.isSvg;
            m["program"] = a.program;
            m["args"] = a.args;
            m["focusKey"] = a.focusKey;
            out.push_back(m);
        }
        return out;
    }

    QVariantList prefixMatches;
    QVariantList subMatches;
    for (const auto& a : apps_) {
        const QString nl = a.name.toLower();
        if (nl.startsWith(q)) {
            prefixMatches.push_back(QVariantMap{
                {"kind", "app"}, {"title", a.name}, {"subtitle", ""},
                {"icon", a.icon}, {"isSvg", a.isSvg},
                {"program", a.program}, {"args", a.args}, {"focusKey", a.focusKey}
            });
        } else if (nl.contains(q) || a.keywords.contains(q) || a.key.contains(q)) {
            subMatches.push_back(QVariantMap{
                {"kind", "app"}, {"title", a.name}, {"subtitle", ""},
                {"icon", a.icon}, {"isSvg", a.isSvg},
                {"program", a.program}, {"args", a.args}, {"focusKey", a.focusKey}
            });
        }
    }
    out = prefixMatches + subMatches;
    return out.mid(0, 16);
}

QVariantList LauncherBackend::searchSpotlight(const QString& query) {
    refreshAppsIfStale();
    const QString raw = query.trimmed();
    const QString q = raw.toLower();
    QVariantList out;

    if (raw.isEmpty()) {
        // Show top 6 quick-launch study apps when Spotlight opens empty
        int count = 0;
        for (const auto& a : apps_) {
            if (!a.featured) continue;
            out.push_back(QVariantMap{
                {"kind", "app"}, {"title", a.name}, {"subtitle", "Application"},
                {"icon", a.icon}, {"isSvg", a.isSvg},
                {"program", a.program}, {"args", a.args}, {"focusKey", a.focusKey}
            });
            if (++count >= 6) break;
        }
        return out;
    }

    // 1. Live Math Calculator
    QString calcAns;
    if (evaluateMath(raw, calcAns)) {
        out.push_back(QVariantMap{
            {"kind", "calc"},
            {"title", QString("= %1").arg(calcAns)},
            {"subtitle", "Press Enter to copy result"},
            {"icon", "calculator"},
            {"isSvg", true},
            {"copyText", calcAns}
        });
    }

    // 2. Quick System Commands
    struct SysCmd { const char* match; const char* title; const char* sub; const char* icon; const char* action; };
    static const SysCmd kSysCmds[] = {
        {"lock", "Lock Screen", "System command", "lock", "lock"},
        {"sleep", "Sleep Laptop", "Suspend to RAM", "moon", "sleep"},
        {"suspend", "Sleep Laptop", "Suspend to RAM", "moon", "sleep"},
        {"restart", "Restart Computer", "Reboot Refraction OS", "restart", "restart"},
        {"reboot", "Restart Computer", "Reboot Refraction OS", "restart", "restart"},
        {"shutdown", "Shut Down", "Power off laptop", "power", "shutdown"},
        {"poweroff", "Shut Down", "Power off laptop", "power", "shutdown"}
    };
    QSet<QString> addedCmds;
    for (const auto& c : kSysCmds) {
        if (QString::fromLatin1(c.match).startsWith(q) && !addedCmds.contains(c.action)) {
            addedCmds.insert(c.action);
            out.push_back(QVariantMap{
                {"kind", "sys"},
                {"title", QString::fromLatin1(c.title)},
                {"subtitle", QString::fromLatin1(c.sub)},
                {"icon", QString::fromLatin1(c.icon)},
                {"isSvg", true},
                {"sysAction", QString::fromLatin1(c.action)}
            });
        }
    }

    // 3. Matching Apps (max 5)
    const QVariantList matchedApps = searchStartApps(raw);
    for (int i = 0; i < matchedApps.size() && i < 5; ++i) {
        QVariantMap m = matchedApps[i].toMap();
        m["subtitle"] = "Application";
        out.push_back(m);
    }

    // 4. Lazy RAM-indexed local files in ~/Data, ~/Documents, ~/Downloads, ~/Desktop (max 4)
    if (q.size() >= 2) {
        ensureFileIndexAsync();
        int fileCount = 0;
        for (const auto& fe : fileIndex_) {
            if (fe.nameLower.contains(q)) {
                out.push_back(QVariantMap{
                    {"kind", "file"},
                    {"title", fe.name},
                    {"subtitle", fe.relDir},
                    {"icon", "file"},
                    {"isSvg", true},
                    {"filePath", fe.path}
                });
                if (++fileCount >= 4) break;
            }
        }
    }

    // 5. Web Search Fallback in Brave
    if (out.size() < 8) {
        out.push_back(QVariantMap{
            {"kind", "web"},
            {"title", QString("Search web for \"%1\"").arg(raw)},
            {"subtitle", "Open in Brave"},
            {"icon", "globe"},
            {"isSvg", true},
            {"query", raw}
        });
    }

    return out.mid(0, 8);
}

bool LauncherBackend::tryFocusExisting(const QString& focusKey) const {
    if (!wayfire_ || focusKey.isEmpty()) return false;
    const QString fk = focusKey.toLower();
    const QVariantList views = wayfire_->views();

    for (const QVariant& item : views) {
        const QVariantMap v = item.toMap();
        const QString a = v.value(QStringLiteral("appId")).toString().toLower();
        const QString t = v.value(QStringLiteral("title")).toString().toLower();
        bool match = false;

        if (fk == "gemini") match = a.contains("refraction-gemini") || a == "gemini";
        else if (fk == "brave") match = a.contains("brave") && !a.contains("gemini");
        else if (fk == "edge") match = a.contains("edge") || a.contains("msedge");
        else if (fk == "pdf") match = a.contains("sumatrapdf") || a.contains("evince") || t.contains("sumatrapdf");
        else match = a.contains(fk) || t.contains(fk);

        if (match) {
            const int vid = v.value(QStringLiteral("id"), -1).toInt();
            if (vid >= 0) {
                if (v.value(QStringLiteral("minimized")).toBool()) {
                    wayfire_->setMinimized(vid, false);
                }
                wayfire_->focusView(vid);
                return true;
            }
        }
    }
    return false;
}

void LauncherBackend::executeItem(const QVariantMap& item) {
    const QString kind = item.value(QStringLiteral("kind")).toString();

    if (kind == "calc") {
        const QString ans = item.value(QStringLiteral("copyText")).toString();
        copyToClipboard(ans);
        emit toastRequested(QStringLiteral("Copied"), ans);
        return;
    }

    if (kind == "sys") {
        const QString act = item.value(QStringLiteral("sysAction")).toString();
        if (act == "lock") triggerLock();
        else if (act == "sleep") QProcess::startDetached(QStringLiteral("systemctl"), {"suspend"});
        else if (act == "restart") triggerRestart();
        else if (act == "shutdown") triggerShutdown();
        return;
    }

    if (kind == "file") {
        const QString path = item.value(QStringLiteral("filePath")).toString();
        if (!path.isEmpty()) {
            QProcess::startDetached(QStringLiteral("xdg-open"), {path});
        }
        return;
    }

    if (kind == "web") {
        const QString q = item.value(QStringLiteral("query")).toString();
        const QString url = QStringLiteral("https://www.google.com/search?q=") + QString::fromUtf8(QUrl::toPercentEncoding(q));
        QProcess::startDetached(QStringLiteral("/usr/local/bin/refraction-brave"), {url});
        return;
    }

    const QString focusKey = item.value(QStringLiteral("focusKey")).toString();
    if (tryFocusExisting(focusKey)) return;

    const QString prog = item.value(QStringLiteral("program")).toString();
    if (!prog.isEmpty()) {
        QProcess::startDetached(prog, item.value(QStringLiteral("args")).toStringList());
    }
}

void LauncherBackend::copyToClipboard(const QString& text) {
    if (auto* cb = QGuiApplication::clipboard()) {
        cb->setText(text, QClipboard::Clipboard);
    }
}

void LauncherBackend::triggerLock() {
    QProcess::startDetached(QStringLiteral("/usr/local/bin/refraction-lock"), {});
}

void LauncherBackend::triggerRestart() {
    QProcess::startDetached(QStringLiteral("/usr/local/bin/refraction-shutdown-ui"), {"reboot"});
}

void LauncherBackend::triggerShutdown() {
    QProcess::startDetached(QStringLiteral("/usr/local/bin/refraction-shutdown-ui"), {"poweroff"});
}
