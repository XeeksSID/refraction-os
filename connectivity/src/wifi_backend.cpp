#include "wifi_backend.hpp"
#include <QDBusConnection>
#include <QDBusMessage>
#include <QDBusPendingCall>
#include <QDBusPendingCallWatcher>
#include <QDBusPendingReply>
#include <QDBusVariant>
#include <QProcess>
#include <QTimer>
#include <algorithm>

WifiBackend::WifiBackend(QObject* parent) : QObject(parent) {
    QDBusConnection::systemBus().connect(
        QStringLiteral("org.freedesktop.NetworkManager"),
        QStringLiteral("/org/freedesktop/NetworkManager"),
        QStringLiteral("org.freedesktop.DBus.Properties"),
        QStringLiteral("PropertiesChanged"),
        this,
        SLOT(onNmPropsChanged(QString,QVariantMap,QStringList)));

    queryRadioStateAsync();
    // Instant cached load first (<40ms), then live background rescan
    detectWifiDeviceAndScan(false);
    QTimer::singleShot(180, this, [this]() {
        if (wifiEnabled_) refresh(true);
    });
}

void WifiBackend::onNmPropsChanged(const QString& iface, const QVariantMap& changed, const QStringList&) {
    if (iface != QStringLiteral("org.freedesktop.NetworkManager")) return;
    if (changed.contains(QStringLiteral("WirelessEnabled"))) {
        const bool next = changed.value(QStringLiteral("WirelessEnabled")).toBool();
        if (next != wifiEnabled_) {
            wifiEnabled_ = next;
            emit stateChanged();
            if (wifiEnabled_) {
                QTimer::singleShot(450, this, [this]() { refresh(true); });
            } else {
                networks_.clear();
                activeProps_.clear();
                statusText_ = QStringLiteral("Wi-Fi is turned off");
                emit networksChanged();
                emit propsChanged();
                emit stateChanged();
            }
        }
    }
}

QStringList WifiBackend::splitNmcli(const QString& line) {
    QStringList out;
    QString cur;
    for (int i = 0; i < line.size(); ++i) {
        if (line[i] == '\\' && i + 1 < line.size() && (line[i + 1] == ':' || line[i + 1] == '\\')) {
            cur.push_back(line[i + 1]);
            ++i;
        } else if (line[i] == ':') {
            out.push_back(cur);
            cur.clear();
        } else {
            cur.push_back(line[i]);
        }
    }
    out.push_back(cur);
    return out;
}

QString WifiBackend::bandFromFreq(const QString& freqStr) {
    const QString digits = freqStr.section(' ', 0, 0).trimmed();
    bool ok = false;
    const int mhz = digits.toInt(&ok);
    if (!ok || mhz <= 0) return {};
    if (mhz >= 5925) return QStringLiteral("6 GHz");
    if (mhz >= 4900) return QStringLiteral("5 GHz");
    return QStringLiteral("2.4 GHz");
}

void WifiBackend::queryRadioStateAsync() {
    auto msg = QDBusMessage::createMethodCall(
        QStringLiteral("org.freedesktop.NetworkManager"),
        QStringLiteral("/org/freedesktop/NetworkManager"),
        QStringLiteral("org.freedesktop.DBus.Properties"),
        QStringLiteral("Get"));
    msg << QStringLiteral("org.freedesktop.NetworkManager")
        << QStringLiteral("WirelessEnabled");

    auto* w = new QDBusPendingCallWatcher(QDBusConnection::systemBus().asyncCall(msg), this);
    connect(w, &QDBusPendingCallWatcher::finished, this, [this, w]() {
        QDBusPendingReply<QDBusVariant> reply = *w;
        w->deleteLater();
        if (!reply.isValid()) return;
        const bool next = reply.value().variant().toBool();
        if (next != wifiEnabled_) {
            wifiEnabled_ = next;
            emit stateChanged();
        }
    });
}

void WifiBackend::setWifiEnabled(bool enabled) {
    wifiEnabled_ = enabled;
    statusText_ = enabled ? QStringLiteral("Turning Wi-Fi on...") : QStringLiteral("Wi-Fi is turned off");
    emit stateChanged();

    if (enabled) {
        QProcess::startDetached(QStringLiteral("rfkill"), {QStringLiteral("unblock"), QStringLiteral("wifi")});
    }

    auto msg = QDBusMessage::createMethodCall(
        QStringLiteral("org.freedesktop.NetworkManager"),
        QStringLiteral("/org/freedesktop/NetworkManager"),
        QStringLiteral("org.freedesktop.DBus.Properties"),
        QStringLiteral("Set"));
    msg << QStringLiteral("org.freedesktop.NetworkManager")
        << QStringLiteral("WirelessEnabled")
        << QVariant::fromValue(QDBusVariant(enabled));
    QDBusConnection::systemBus().asyncCall(msg);

    if (!enabled) {
        networks_.clear();
        activeProps_.clear();
        emit networksChanged();
        emit propsChanged();
    } else {
        QTimer::singleShot(650, this, [this]() { refresh(true); });
    }
}

void WifiBackend::refresh(bool rescan) {
    if (!wifiEnabled_) {
        statusText_ = QStringLiteral("Wi-Fi is turned off");
        emit stateChanged();
        return;
    }
    if (rescan) {
        scanning_ = true;
        emit stateChanged();
    }
    detectWifiDeviceAndScan(rescan);
}

void WifiBackend::detectWifiDeviceAndScan(bool rescan) {
    auto* proc = new QProcess(this);
    connect(proc, QOverload<int, QProcess::ExitStatus>::of(&QProcess::finished), this,
            [this, proc, rescan](int, QProcess::ExitStatus) {
        const QString out = QString::fromUtf8(proc->readAllStandardOutput());
        proc->deleteLater();
        wifiDevice_.clear();
        activeConName_.clear();
        for (const QString& ln : out.split('\n', Qt::SkipEmptyParts)) {
            const auto p = splitNmcli(ln);
            if (p.size() >= 4 && p[1] == QStringLiteral("wifi")) {
                wifiDevice_ = p[0];
                if (p[2] == QStringLiteral("connected")) activeConName_ = p[3];
                break;
            }
        }
        fetchSavedAndScan(rescan);
    });
    proc->start(QStringLiteral("nmcli"), {
        QStringLiteral("-t"), QStringLiteral("-f"), QStringLiteral("DEVICE,TYPE,STATE,CONNECTION"),
        QStringLiteral("device")
    });
}

void WifiBackend::fetchSavedAndScan(bool rescan) {
    auto* proc = new QProcess(this);
    connect(proc, QOverload<int, QProcess::ExitStatus>::of(&QProcess::finished), this,
            [this, proc, rescan](int, QProcess::ExitStatus) {
        const QString out = QString::fromUtf8(proc->readAllStandardOutput());
        proc->deleteLater();
        savedMap_.clear();
        QVariantList savedList;
        for (const QString& ln : out.split('\n', Qt::SkipEmptyParts)) {
            const auto p = splitNmcli(ln);
            if (p.size() < 4) continue;
            if (p[2] != QStringLiteral("802-11-wireless")) continue;
            SavedProfile sp;
            sp.name = p[0];
            sp.uuid = p[1];
            sp.autoconnect = (p[3].compare(QStringLiteral("yes"), Qt::CaseInsensitive) == 0);
            savedMap_.insert(sp.name, sp);

            savedList.push_back(QVariantMap{
                {"name", sp.name},
                {"uuid", sp.uuid},
                {"autoconnect", sp.autoconnect},
                {"connected", sp.name == activeConName_}
            });
        }
        savedNetworks_ = savedList;
        runWifiList(rescan);
    });
    proc->start(QStringLiteral("nmcli"), {
        QStringLiteral("-t"), QStringLiteral("-f"), QStringLiteral("NAME,UUID,TYPE,AUTOCONNECT"),
        QStringLiteral("connection"), QStringLiteral("show")
    });
}

void WifiBackend::runWifiList(bool rescan) {
    auto* proc = new QProcess(this);
    connect(proc, QOverload<int, QProcess::ExitStatus>::of(&QProcess::finished), this,
            [this, proc](int, QProcess::ExitStatus) {
        const QString out = QString::fromUtf8(proc->readAllStandardOutput());
        proc->deleteLater();
        scanning_ = false;
        parseWifiList(out);
    });
    proc->start(QStringLiteral("nmcli"), {
        QStringLiteral("-t"),
        QStringLiteral("-f"), QStringLiteral("IN-USE,SSID,SIGNAL,SECURITY,FREQ,RATE,CHAN"),
        QStringLiteral("device"), QStringLiteral("wifi"), QStringLiteral("list"),
        QStringLiteral("--rescan"), rescan ? QStringLiteral("yes") : QStringLiteral("no")
    });
}

void WifiBackend::parseWifiList(const QString& raw) {
    struct Entry {
        bool connected = false;
        QString ssid;
        int signal = 0;
        QString security;
        QString band;
        QString rate;
        QString chan;
    };

    QHash<QString, Entry> dedup;
    for (const QString& ln : raw.split('\n', Qt::SkipEmptyParts)) {
        const auto p = splitNmcli(ln);
        if (p.size() < 7) continue;
        const QString ssid = p[1].trimmed();
        if (ssid.isEmpty()) continue;

        Entry e;
        e.connected = (p[0].trimmed() == QStringLiteral("*"));
        e.ssid = ssid;
        e.signal = p[2].trimmed().toInt();
        e.security = p[3].trimmed();
        if (e.security == QStringLiteral("--")) e.security.clear();
        e.band = bandFromFreq(p[4].trimmed());
        e.rate = p[5].trimmed();
        e.chan = p[6].trimmed();

        auto it = dedup.find(ssid);
        if (it == dedup.end() || e.connected || (!it->connected && e.signal > it->signal)) {
            dedup.insert(ssid, e);
        }
    }

    QList<Entry> list = dedup.values();
    std::sort(list.begin(), list.end(), [this](const Entry& a, const Entry& b) {
        if (a.connected != b.connected) return a.connected;
        const bool aSaved = savedMap_.contains(a.ssid);
        const bool bSaved = savedMap_.contains(b.ssid);
        if (aSaved != bSaved) return aSaved;
        return a.signal > b.signal;
    });

    QVariantList out;
    out.reserve(list.size());
    for (const Entry& e : list) {
        const bool isSaved = savedMap_.contains(e.ssid) || (e.connected && !activeConName_.isEmpty());
        const QString conName = (e.connected && !activeConName_.isEmpty())
            ? activeConName_
            : (savedMap_.contains(e.ssid) ? savedMap_.value(e.ssid).name : e.ssid);
        const bool autoConn = savedMap_.contains(conName) ? savedMap_.value(conName).autoconnect : true;

        QString iconName = QStringLiteral("wifi");
        if (e.signal < 30) iconName = QStringLiteral("wifi-1");
        else if (e.signal < 55) iconName = QStringLiteral("wifi-2");
        else if (e.signal < 78) iconName = QStringLiteral("wifi-3");

        out.push_back(QVariantMap{
            {"ssid", e.ssid},
            {"connected", e.connected},
            {"signal", e.signal},
            {"secured", !e.security.isEmpty()},
            {"security", e.security.isEmpty() ? QStringLiteral("Open") : e.security},
            {"band", e.band},
            {"rate", e.rate},
            {"channel", e.chan},
            {"saved", isSaved},
            {"conName", conName},
            {"autoconnect", autoConn},
            {"icon", iconName}
        });
    }

    networks_ = std::move(out);
    if (!wifiEnabled_) {
        statusText_ = QStringLiteral("Wi-Fi is turned off");
    } else if (wifiDevice_.isEmpty()) {
        statusText_ = QStringLiteral("No Wi-Fi adapter detected");
    } else if (networks_.isEmpty()) {
        statusText_ = QStringLiteral("No networks found — click Refresh");
    } else {
        statusText_.clear();
    }
    emit networksChanged();
    emit stateChanged();
}

void WifiBackend::connectNetwork(const QString& ssid, const QString& password,
                                 bool autoconnect, bool isSaved, const QString& conName) {
    if (ssid.trimmed().isEmpty()) return;
    busy_ = true;
    statusText_ = QString("Connecting to %1...").arg(ssid);
    emit stateChanged();

    auto* proc = new QProcess(this);
    const QString targetCon = conName.isEmpty() ? ssid : conName;
    connect(proc, QOverload<int, QProcess::ExitStatus>::of(&QProcess::finished), this,
            [this, proc, ssid, autoconnect, targetCon](int code, QProcess::ExitStatus) {
        const QString err = QString::fromUtf8(proc->readAllStandardError()).trimmed();
        proc->deleteLater();
        busy_ = false;
        if (code == 0) {
            statusText_.clear();
            QProcess::startDetached(QStringLiteral("nmcli"), {
                QStringLiteral("connection"), QStringLiteral("modify"), targetCon,
                QStringLiteral("connection.autoconnect"),
                autoconnect ? QStringLiteral("yes") : QStringLiteral("no")
            });
            refresh(false);
        } else {
            statusText_ = err.isEmpty() ? QStringLiteral("Could not connect — check password") : err.section('\n', 0, 0);
            emit stateChanged();
        }
    });

    if (isSaved && password.isEmpty()) {
        proc->start(QStringLiteral("nmcli"), {QStringLiteral("connection"), QStringLiteral("up"), targetCon});
    } else {
        QStringList args = {QStringLiteral("device"), QStringLiteral("wifi"), QStringLiteral("connect"), ssid};
        if (!password.isEmpty()) args << QStringLiteral("password") << password;
        proc->start(QStringLiteral("nmcli"), args);
    }
}

void WifiBackend::connectHidden(const QString& ssid, const QString& password, bool autoconnect) {
    const QString s = ssid.trimmed();
    if (s.isEmpty()) return;
    busy_ = true;
    statusText_ = QString("Connecting to hidden network %1...").arg(s);
    emit stateChanged();

    auto* proc = new QProcess(this);
    connect(proc, QOverload<int, QProcess::ExitStatus>::of(&QProcess::finished), this,
            [this, proc, s, autoconnect](int code, QProcess::ExitStatus) {
        const QString err = QString::fromUtf8(proc->readAllStandardError()).trimmed();
        proc->deleteLater();
        busy_ = false;
        if (code == 0) {
            statusText_.clear();
            QProcess::startDetached(QStringLiteral("nmcli"), {
                QStringLiteral("connection"), QStringLiteral("modify"), s,
                QStringLiteral("connection.autoconnect"),
                autoconnect ? QStringLiteral("yes") : QStringLiteral("no")
            });
            refresh(false);
        } else {
            statusText_ = err.isEmpty() ? QStringLiteral("Failed to join hidden network") : err.section('\n', 0, 0);
            emit stateChanged();
        }
    });

    QStringList args = {QStringLiteral("device"), QStringLiteral("wifi"), QStringLiteral("connect"), s};
    if (!password.isEmpty()) args << QStringLiteral("password") << password;
    args << QStringLiteral("hidden") << QStringLiteral("yes");
    proc->start(QStringLiteral("nmcli"), args);
}

void WifiBackend::disconnectActive() {
    if (wifiDevice_.isEmpty()) return;
    busy_ = true;
    statusText_ = QStringLiteral("Disconnecting...");
    emit stateChanged();

    auto* proc = new QProcess(this);
    connect(proc, QOverload<int, QProcess::ExitStatus>::of(&QProcess::finished), this,
            [this, proc](int, QProcess::ExitStatus) {
        proc->deleteLater();
        busy_ = false;
        activeProps_.clear();
        emit propsChanged();
        refresh(false);
    });
    proc->start(QStringLiteral("nmcli"), {QStringLiteral("device"), QStringLiteral("disconnect"), wifiDevice_});
}

void WifiBackend::forgetNetwork(const QString& conName) {
    if (conName.isEmpty()) return;
    busy_ = true;
    statusText_ = QString("Forgetting %1...").arg(conName);
    emit stateChanged();

    auto* proc = new QProcess(this);
    connect(proc, QOverload<int, QProcess::ExitStatus>::of(&QProcess::finished), this,
            [this, proc](int, QProcess::ExitStatus) {
        proc->deleteLater();
        busy_ = false;
        activeProps_.clear();
        clearRevealedPassword();
        emit propsChanged();
        refresh(false);
    });
    proc->start(QStringLiteral("nmcli"), {QStringLiteral("connection"), QStringLiteral("delete"), conName});
}

void WifiBackend::loadActiveProperties(const QString& conName) {
    clearRevealedPassword();
    if (wifiDevice_.isEmpty() || conName.isEmpty()) return;

    auto* devProc = new QProcess(this);
    connect(devProc, QOverload<int, QProcess::ExitStatus>::of(&QProcess::finished), this,
            [this, devProc, conName](int, QProcess::ExitStatus) {
        const QString devOut = QString::fromUtf8(devProc->readAllStandardOutput());
        devProc->deleteLater();

        QVariantMap props;
        props["conName"] = conName;
        for (const QString& ln : devOut.split('\n', Qt::SkipEmptyParts)) {
            const int sep = ln.indexOf(':');
            if (sep <= 0) continue;
            const QString k = ln.left(sep).trimmed();
            const QString v = ln.mid(sep + 1).trimmed();
            if (k.startsWith(QStringLiteral("IP4.ADDRESS")) && !props.contains("ip")) props["ip"] = v.section('/', 0, 0);
            else if (k == QStringLiteral("IP4.GATEWAY")) props["gateway"] = v;
            else if (k.startsWith(QStringLiteral("IP4.DNS")) && !props.contains("dns")) props["dns"] = v;
            else if (k == QStringLiteral("GENERAL.HWADDR")) props["mac"] = v;
        }

        auto* conProc = new QProcess(this);
        connect(conProc, QOverload<int, QProcess::ExitStatus>::of(&QProcess::finished), this,
                [this, conProc, props](int, QProcess::ExitStatus) mutable {
            const QString conOut = QString::fromUtf8(conProc->readAllStandardOutput());
            conProc->deleteLater();
            bool autoConn = true;
            bool metered = false;
            bool randMac = false;
            for (const QString& ln : conOut.split('\n', Qt::SkipEmptyParts)) {
                const int sep = ln.indexOf(':');
                if (sep <= 0) continue;
                const QString k = ln.left(sep).trimmed();
                const QString v = ln.mid(sep + 1).trimmed();
                if (k == QStringLiteral("connection.autoconnect")) autoConn = (v == QStringLiteral("yes"));
                else if (k == QStringLiteral("connection.metered")) metered = (v == QStringLiteral("yes") || v == QStringLiteral("1"));
                else if (k == QStringLiteral("802-11-wireless.cloned-mac-address")) randMac = (v == QStringLiteral("random") || v == QStringLiteral("stable"));
            }
            props["autoconnect"] = autoConn;
            props["metered"] = metered;
            props["randomMac"] = randMac;
            activeProps_ = props;
            emit propsChanged();
        });
        conProc->start(QStringLiteral("nmcli"), {
            QStringLiteral("-t"),
            QStringLiteral("-f"), QStringLiteral("connection.autoconnect,connection.metered,802-11-wireless.cloned-mac-address"),
            QStringLiteral("connection"), QStringLiteral("show"), conName
        });
    });

    devProc->start(QStringLiteral("nmcli"), {
        QStringLiteral("-t"),
        QStringLiteral("-f"), QStringLiteral("IP4.ADDRESS,IP4.GATEWAY,IP4.DNS,GENERAL.HWADDR"),
        QStringLiteral("device"), QStringLiteral("show"), wifiDevice_
    });
}

void WifiBackend::setAutoconnect(const QString& conName, bool enabled) {
    if (conName.isEmpty()) return;
    auto* proc = new QProcess(this);
    connect(proc, QOverload<int, QProcess::ExitStatus>::of(&QProcess::finished), this,
            [this, proc, conName, enabled](int, QProcess::ExitStatus) {
        proc->deleteLater();
        if (activeProps_.value("conName").toString() == conName) {
            activeProps_["autoconnect"] = enabled;
            emit propsChanged();
        }
        refresh(false);
    });
    proc->start(QStringLiteral("nmcli"), {
        QStringLiteral("connection"), QStringLiteral("modify"), conName,
        QStringLiteral("connection.autoconnect"), enabled ? QStringLiteral("yes") : QStringLiteral("no")
    });
}

void WifiBackend::setMetered(const QString& conName, bool enabled) {
    if (conName.isEmpty()) return;
    auto* proc = new QProcess(this);
    connect(proc, QOverload<int, QProcess::ExitStatus>::of(&QProcess::finished), this,
            [this, proc, conName, enabled](int, QProcess::ExitStatus) {
        proc->deleteLater();
        if (activeProps_.value("conName").toString() == conName) {
            activeProps_["metered"] = enabled;
            emit propsChanged();
        }
    });
    proc->start(QStringLiteral("nmcli"), {
        QStringLiteral("connection"), QStringLiteral("modify"), conName,
        QStringLiteral("connection.metered"), enabled ? QStringLiteral("yes") : QStringLiteral("no")
    });
}

void WifiBackend::setRandomMac(const QString& conName, bool enabled) {
    if (conName.isEmpty()) return;
    auto* proc = new QProcess(this);
    connect(proc, QOverload<int, QProcess::ExitStatus>::of(&QProcess::finished), this,
            [this, proc, conName, enabled](int, QProcess::ExitStatus) {
        proc->deleteLater();
        if (activeProps_.value("conName").toString() == conName) {
            activeProps_["randomMac"] = enabled;
            emit propsChanged();
        }
    });
    proc->start(QStringLiteral("nmcli"), {
        QStringLiteral("connection"), QStringLiteral("modify"), conName,
        QStringLiteral("802-11-wireless.cloned-mac-address"),
        enabled ? QStringLiteral("random") : QStringLiteral("preserve")
    });
}

void WifiBackend::revealPassword(const QString& conName) {
    if (conName.isEmpty()) return;
    auto* proc = new QProcess(this);
    connect(proc, QOverload<int, QProcess::ExitStatus>::of(&QProcess::finished), this,
            [this, proc](int code, QProcess::ExitStatus) {
        const QString out = QString::fromUtf8(proc->readAllStandardOutput()).trimmed();
        proc->deleteLater();
        revealedPassword_ = (code == 0 && !out.isEmpty()) ? out : QStringLiteral("(Open or not stored)");
        emit passwordChanged();
    });
    proc->start(QStringLiteral("nmcli"), {
        QStringLiteral("-s"), QStringLiteral("-g"), QStringLiteral("802-11-wireless-security.psk"),
        QStringLiteral("connection"), QStringLiteral("show"), conName
    });
}

void WifiBackend::clearRevealedPassword() {
    if (!revealedPassword_.isEmpty()) {
        revealedPassword_.clear();
        emit passwordChanged();
    }
}

void WifiBackend::copyText(const QString& text) {
    if (text.isEmpty()) return;
    QProcess::startDetached(QStringLiteral("wl-copy"), {QStringLiteral("--"), text});
}
