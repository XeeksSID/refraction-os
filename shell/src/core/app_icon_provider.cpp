#include "core/app_icon_provider.hpp"
#include <QFileInfo>
#include <QIcon>
#include <QPainter>
#include <QSvgRenderer>
#include <QUrl>

AppIconProvider::AppIconProvider() : QQuickImageProvider(QQuickImageProvider::Image) {}

QImage AppIconProvider::requestImage(const QString& id, QSize* size, const QSize& requestedSize) {
    const int w = (requestedSize.width() > 0) ? requestedSize.width() : 64;
    const int h = (requestedSize.height() > 0) ? requestedSize.height() : 64;
    const QString ref = QUrl::fromPercentEncoding(id.toUtf8()).trimmed();

    QImage img;
    if (!ref.isEmpty() && ref.startsWith('/') && QFileInfo::exists(ref)) {
        if (ref.endsWith(QStringLiteral(".svg"), Qt::CaseInsensitive)) {
            QSvgRenderer renderer(ref);
            if (renderer.isValid()) {
                img = QImage(w, h, QImage::Format_ARGB32_Premultiplied);
                img.fill(Qt::transparent);
                QPainter p(&img);
                p.setRenderHint(QPainter::Antialiasing, true);
                renderer.render(&p);
            }
        } else {
            QImage loaded(ref);
            if (!loaded.isNull()) {
                img = loaded.scaled(w, h, Qt::KeepAspectRatio, Qt::SmoothTransformation);
            }
        }
    }

    if (img.isNull()) {
        QIcon icon;
        if (!ref.isEmpty()) icon = QIcon::fromTheme(ref);
        if (icon.isNull()) icon = QIcon::fromTheme(QStringLiteral("application-x-executable"));
        if (!icon.isNull()) {
            img = icon.pixmap(w, h).toImage();
        }
    }

    if (img.isNull()) {
        img = QImage(w, h, QImage::Format_ARGB32_Premultiplied);
        img.fill(Qt::transparent);
    }

    if (size) *size = img.size();
    return img;
}
