#include "core/clipboard_store.hpp"
#include <QByteArray>
#include <QDateTime>
#include <QTimer>
#include <QVariantMap>

ClipboardStore::ClipboardStore(QObject* parent) : QObject(parent) {
    connect(&watcher_, QOverload<int, QProcess::ExitStatus>::of(&QProcess::finished), this, [this]() {
        QTimer::singleShot(2000, this, &ClipboardStore::startWatcher);
    });
    startWatcher();
}

ClipboardStore::~ClipboardStore() {
    watcher_.disconnect();
    if (watcher_.state() != QProcess::NotRunning) {
        watcher_.terminate();
        if (!watcher_.waitForFinished(300)) watcher_.kill();
    }
}

void ClipboardStore::startWatcher() {
    if (watcher_.state() != QProcess::NotRunning) return;
    // Pure RAM-only background Wayland clipboard listener (uses wl-clipboard's zwlr_data_control)
    watcher_.start(QStringLiteral("wl-paste"),
                   {QStringLiteral("--type"), QStringLiteral("text/plain"),
                    QStringLiteral("--watch"), QStringLiteral("/usr/bin/refraction-ctl"),
                    QStringLiteral("clip-stdin")});
}

void ClipboardStore::pushHexPayload(const QString& hexUtf8) {
    const QByteArray raw = QByteArray::fromHex(hexUtf8.toLatin1());
    const QString text = QString::fromUtf8(raw);
    const QString trimmed = text.trimmed();
    if (trimmed.isEmpty()) return;

    // Deduplicate: move existing entry to top
    for (int i = 0; i < items_.size(); ++i) {
        if (items_[i].toMap().value(QStringLiteral("text")).toString() == text) {
            items_.removeAt(i);
            break;
        }
    }

    QString preview = trimmed;
    preview.replace('\n', QStringLiteral(" ↵ "));
    preview.replace('\r', QString());
    preview.replace('\t', QStringLiteral(" "));
    if (preview.size() > 140) preview = preview.left(139) + QStringLiteral("…");

    items_.prepend(QVariantMap{
        {"id", nextId_++},
        {"text", text},
        {"preview", preview},
        {"time", QDateTime::currentDateTime().toString(QStringLiteral("HH:mm"))}
    });

    while (items_.size() > 30) items_.removeLast();
    emit itemsChanged();
}

QVariantList ClipboardStore::search(const QString& query) const {
    const QString q = query.trimmed().toLower();
    if (q.isEmpty()) return items_;
    QVariantList out;
    for (const QVariant& item : items_) {
        const auto m = item.toMap();
        if (m.value(QStringLiteral("text")).toString().toLower().contains(q)) {
            out.push_back(m);
        }
    }
    return out;
}

void ClipboardStore::selectById(int id) {
    for (int i = 0; i < items_.size(); ++i) {
        const auto m = items_[i].toMap();
        if (m.value(QStringLiteral("id"), -1).toInt() == id) {
            const QString text = m.value(QStringLiteral("text")).toString();
            QProcess::startDetached(QStringLiteral("wl-copy"), {QStringLiteral("--"), text});
            return;
        }
    }
}

void ClipboardStore::removeById(int id) {
    for (int i = 0; i < items_.size(); ++i) {
        if (items_[i].toMap().value(QStringLiteral("id"), -1).toInt() == id) {
            items_.removeAt(i);
            emit itemsChanged();
            return;
        }
    }
}

void ClipboardStore::clearAll() {
    if (items_.isEmpty()) return;
    items_.clear();
    emit itemsChanged();
}
