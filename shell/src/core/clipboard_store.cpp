#include "core/clipboard_store.hpp"
#include <QByteArray>
#include <QCryptographicHash>
#include <QDateTime>
#include <QFile>
#include <QImageReader>
#include <QTimer>
#include <QVariantMap>

ClipboardStore::ClipboardStore(QObject* parent) : QObject(parent) {
    connect(&textWatcher_, QOverload<int, QProcess::ExitStatus>::of(&QProcess::finished), this, [this]() {
        QTimer::singleShot(2000, this, &ClipboardStore::startTextWatcher);
    });
    connect(&imageWatcher_, QOverload<int, QProcess::ExitStatus>::of(&QProcess::finished), this, [this]() {
        QTimer::singleShot(2000, this, &ClipboardStore::startImageWatcher);
    });
    startTextWatcher();
    startImageWatcher();
}

ClipboardStore::~ClipboardStore() {
    textWatcher_.disconnect();
    imageWatcher_.disconnect();
    for (QProcess* p : {&textWatcher_, &imageWatcher_}) {
        if (p->state() != QProcess::NotRunning) {
            p->terminate();
            if (!p->waitForFinished(250)) p->kill();
        }
    }
    clearAll();
}

void ClipboardStore::startTextWatcher() {
    if (textWatcher_.state() != QProcess::NotRunning) return;
    textWatcher_.start(QStringLiteral("wl-paste"),
                       {QStringLiteral("--type"), QStringLiteral("text/plain"),
                        QStringLiteral("--watch"), QStringLiteral("/usr/bin/refraction-ctl"),
                        QStringLiteral("clip-stdin")});
}

void ClipboardStore::startImageWatcher() {
    if (imageWatcher_.state() != QProcess::NotRunning) return;
    imageWatcher_.start(QStringLiteral("wl-paste"),
                        {QStringLiteral("--type"), QStringLiteral("image/png"),
                         QStringLiteral("--watch"), QStringLiteral("/usr/bin/refraction-ctl"),
                         QStringLiteral("clip-img-stdin")});
}

void ClipboardStore::pushHexPayload(const QString& hexUtf8) {
    const QByteArray raw = QByteArray::fromHex(hexUtf8.toLatin1());
    const QString text = QString::fromUtf8(raw);
    const QString trimmed = text.trimmed();
    if (trimmed.isEmpty()) return;

    for (int i = 0; i < items_.size(); ++i) {
        const auto m = items_[i].toMap();
        if (m.value(QStringLiteral("kind")).toString() == "text" &&
            m.value(QStringLiteral("text")).toString() == text) {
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
        {"kind", "text"},
        {"text", text},
        {"preview", preview},
        {"imgPath", ""},
        {"time", QDateTime::currentDateTime().toString(QStringLiteral("HH:mm"))}
    });

    trimItems();
    emit itemsChanged();
}

void ClipboardStore::pushImagePath(const QString& imgPath) {
    QFile f(imgPath);
    if (!f.open(QIODevice::ReadOnly)) return;
    const QByteArray data = f.readAll();
    f.close();

    // Verify valid PNG magic header
    if (data.size() < 24 || !data.startsWith("\x89PNG\r\n\x1a\n")) {
        QFile::remove(imgPath);
        return;
    }

    const QString hash = QString::fromLatin1(QCryptographicHash::hash(data, QCryptographicHash::Sha256).toHex());
    for (int i = 0; i < items_.size(); ++i) {
        const auto m = items_[i].toMap();
        if (m.value(QStringLiteral("kind")).toString() == "image" &&
            m.value(QStringLiteral("hash")).toString() == hash) {
            QFile::remove(imgPath); // duplicate screenshot: reuse existing RAM file and bump to top
            QVariantMap existing = m;
            existing["time"] = QDateTime::currentDateTime().toString(QStringLiteral("HH:mm"));
            items_.removeAt(i);
            items_.prepend(existing);
            emit itemsChanged();
            return;
        }
    }

    QImageReader reader(imgPath);
    const QSize dim = reader.size();
    const QString label = dim.isValid()
        ? QString("Screenshot (%1×%2)").arg(dim.width()).arg(dim.height())
        : QStringLiteral("Screenshot (PNG)");

    items_.prepend(QVariantMap{
        {"id", nextId_++},
        {"kind", "image"},
        {"hash", hash},
        {"text", label},
        {"preview", label},
        {"imgPath", imgPath},
        {"time", QDateTime::currentDateTime().toString(QStringLiteral("HH:mm"))}
    });

    trimItems();
    emit itemsChanged();
}

void ClipboardStore::trimItems() {
    int imgCount = 0;
    for (int i = 0; i < items_.size();) {
        const auto m = items_[i].toMap();
        const bool isImg = (m.value(QStringLiteral("kind")).toString() == "image");
        if (isImg) ++imgCount;
        if (i >= 35 || (isImg && imgCount > 15)) {
            if (isImg) QFile::remove(m.value(QStringLiteral("imgPath")).toString());
            items_.removeAt(i);
        } else {
            ++i;
        }
    }
}

QVariantList ClipboardStore::search(const QString& query) const {
    const QString q = query.trimmed().toLower();
    if (q.isEmpty()) return items_;
    QVariantList out;
    for (const QVariant& item : items_) {
        const auto m = item.toMap();
        if (m.value(QStringLiteral("text")).toString().toLower().contains(q) ||
            m.value(QStringLiteral("preview")).toString().toLower().contains(q)) {
            out.push_back(m);
        }
    }
    return out;
}

void ClipboardStore::selectById(int id) {
    for (int i = 0; i < items_.size(); ++i) {
        const auto m = items_[i].toMap();
        if (m.value(QStringLiteral("id"), -1).toInt() == id) {
            if (m.value(QStringLiteral("kind")).toString() == "image") {
                const QString path = m.value(QStringLiteral("imgPath")).toString();
                if (QFile::exists(path)) {
                    QProcess::startDetached(QStringLiteral("bash"),
                                            {QStringLiteral("-c"),
                                             QStringLiteral("wl-copy --type image/png < \"$1\""),
                                             QStringLiteral("_"), path});
                }
            } else {
                const QString text = m.value(QStringLiteral("text")).toString();
                QProcess::startDetached(QStringLiteral("wl-copy"), {QStringLiteral("--"), text});
            }
            return;
        }
    }
}

void ClipboardStore::removeById(int id) {
    for (int i = 0; i < items_.size(); ++i) {
        const auto m = items_[i].toMap();
        if (m.value(QStringLiteral("id"), -1).toInt() == id) {
            if (m.value(QStringLiteral("kind")).toString() == "image") {
                QFile::remove(m.value(QStringLiteral("imgPath")).toString());
            }
            items_.removeAt(i);
            emit itemsChanged();
            return;
        }
    }
}

void ClipboardStore::clearAll() {
    for (const QVariant& item : items_) {
        const auto m = item.toMap();
        if (m.value(QStringLiteral("kind")).toString() == "image") {
            QFile::remove(m.value(QStringLiteral("imgPath")).toString());
        }
    }
    if (items_.isEmpty()) return;
    items_.clear();
    emit itemsChanged();
}
