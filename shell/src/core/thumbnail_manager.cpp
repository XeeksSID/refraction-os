#include "core/thumbnail_manager.hpp"
#include "core/wayfire_ipc.hpp"
#include <QDir>
#include <QFile>
#include <QFileInfo>
#include <QGuiApplication>
#include <QScreen>
#include <QVariantMap>
#include <algorithm>
#include <unistd.h>

ThumbnailManager::ThumbnailManager(WayfireIpcClient* wayfire, QObject* parent)
    : QObject(parent), wayfire_(wayfire) {
    clock_.start();
    thumbDir_ = QString("/dev/shm/refraction-thumbs-%1").arg(::getuid());
    QDir().mkpath(thumbDir_);

    connect(&proc_, QOverload<int, QProcess::ExitStatus>::of(&QProcess::finished),
            this, [this](int exitCode, QProcess::ExitStatus status) {
                const int vid = capturingId_;
                const QString tmp = capturingTmpPath_;
                capturingId_ = -1;
                capturingTmpPath_.clear();

                if (vid >= 0 && status == QProcess::NormalExit && exitCode == 0 && QFileInfo::exists(tmp)) {
                    const QString finalPath = pathFor(vid);
                    QFile::remove(finalPath);
                    if (QFile::rename(tmp, finalPath)) {
                        revisions_[vid] = revisions_.value(vid, 0) + 1;
                        version_ += 1;
                        emit updated();
                        return;
                    }
                }
                if (!tmp.isEmpty()) QFile::remove(tmp);
            });

    if (wayfire_) {
        connect(wayfire_, &WayfireIpcClient::viewsChanged, this, &ThumbnailManager::onViewsChanged);
    }

    // Gently refresh the active window's RAM thumbnail every 4s (0% HDD I/O, skips idle/minimized)
    periodicTimer_.setInterval(4000);
    connect(&periodicTimer_, &QTimer::timeout, this, &ThumbnailManager::captureActiveNow);
    periodicTimer_.start();
}

ThumbnailManager::~ThumbnailManager() {
    proc_.disconnect();
    if (proc_.state() != QProcess::NotRunning) {
        proc_.kill();
        proc_.waitForFinished(200);
    }
}

QString ThumbnailManager::pathFor(int viewId) const {
    return QString("%1/win_%2.png").arg(thumbDir_).arg(viewId);
}

void ThumbnailManager::onViewsChanged() {
    pruneClosedViews();
    captureActiveNow();
}

void ThumbnailManager::pruneClosedViews() {
    if (!wayfire_) return;
    QSet<int> alive;
    for (const QVariant& item : wayfire_->views()) {
        const int id = item.toMap().value(QStringLiteral("id"), -1).toInt();
        if (id >= 0) alive.insert(id);
    }

    auto it = revisions_.begin();
    while (it != revisions_.end()) {
        if (!alive.contains(it.key())) {
            QFile::remove(pathFor(it.key()));
            lastCaptureMs_.remove(it.key());
            it = revisions_.erase(it);
        } else {
            ++it;
        }
    }
}

void ThumbnailManager::captureActiveNow() {
    if (!wayfire_ || proc_.state() != QProcess::NotRunning) return;
    if (wayfire_->aeroPeeking()) return;

    int sw = 1366, sh = 768;
    if (auto* scr = QGuiApplication::primaryScreen()) {
        const auto g = scr->geometry();
        sw = g.width();
        sh = g.height();
    }

    for (const QVariant& item : wayfire_->views()) {
        const QVariantMap v = item.toMap();
        if (!v.value(QStringLiteral("activated")).toBool() || v.value(QStringLiteral("minimized")).toBool()) continue;

        const int vid = v.value(QStringLiteral("id"), -1).toInt();
        if (vid < 0) continue;

        const qint64 nowMs = clock_.elapsed();
        if (lastCaptureMs_.contains(vid) && (nowMs - lastCaptureMs_.value(vid)) < 1800) return;

        int x = v.value(QStringLiteral("x"), 0).toInt();
        int y = v.value(QStringLiteral("y"), 0).toInt();
        int w = v.value(QStringLiteral("width"), 0).toInt();
        int h = v.value(QStringLiteral("height"), 0).toInt();

        // Clamp strictly inside screen bounds so grim never errors on offscreen window edges
        const int x1 = std::clamp(x, 0, sw);
        const int y1 = std::clamp(y, 0, sh);
        const int x2 = std::clamp(x + w, 0, sw);
        const int y2 = std::clamp(y + h, 0, sh);
        const int cw = x2 - x1;
        const int ch = y2 - y1;
        if (cw < 80 || ch < 60) return;

        lastCaptureMs_[vid] = nowMs;
        capturingId_ = vid;
        capturingTmpPath_ = QString("%1/win_%2.tmp.png").arg(thumbDir_).arg(vid);
        const QString geom = QString("%1,%2 %3x%4").arg(x1).arg(y1).arg(cw).arg(ch);
        proc_.start(QStringLiteral("grim"),
                    {QStringLiteral("-s"), QStringLiteral("0.28"),
                     QStringLiteral("-g"), geom,
                     capturingTmpPath_});
        return;
    }
}
