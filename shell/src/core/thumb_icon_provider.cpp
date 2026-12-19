#include "core/thumb_icon_provider.hpp"
#include "core/thumbnail_manager.hpp"
#include <QFileInfo>

ThumbIconProvider::ThumbIconProvider(ThumbnailManager* mgr)
    : QQuickImageProvider(QQuickImageProvider::Image), mgr_(mgr) {}

QImage ThumbIconProvider::requestImage(const QString& id, QSize* size, const QSize& requestedSize) {
    const int slash = id.indexOf('/');
    const int vid = (slash > 0 ? id.left(slash) : id).toInt();

    QImage img;
    if (mgr_ && vid >= 0) {
        const QString path = mgr_->pathFor(vid);
        if (QFileInfo::exists(path)) {
            img.load(path);
        }
    }

    if (!img.isNull() && requestedSize.width() > 0 && requestedSize.height() > 0) {
        img = img.scaled(requestedSize, Qt::KeepAspectRatioByExpanding, Qt::SmoothTransformation);
    }

    if (img.isNull()) {
        img = QImage(1, 1, QImage::Format_ARGB32_Premultiplied);
        img.fill(Qt::transparent);
    }
    if (size) *size = img.size();
    return img;
}
