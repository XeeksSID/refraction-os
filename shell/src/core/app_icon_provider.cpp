#include "core/app_icon_provider.hpp"
#include <QFileInfo>
#include <QIcon>
#include <QPainter>
#include <QSvgRenderer>
#include <QUrl>

namespace {
QImage renderFallbackAppIcon(int w, int h) {
    static const QByteArray kFallbackSvg = R"(
<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 48 48">
  <rect x="4" y="4" width="40" height="40" rx="11" fill="#223042" stroke="#73a9c6" stroke-opacity="0.55" stroke-width="2"/>
  <rect x="11" y="13" width="26" height="22" rx="4" fill="none" stroke="#e2e8f0" stroke-width="2.2"/>
  <line x1="11" y1="19" x2="37" y2="19" stroke="#e2e8f0" stroke-width="1.8"/>
  <circle cx="15" cy="16" r="1.2" fill="#ff5f57"/>
  <circle cx="19" cy="16" r="1.2" fill="#febc2e"/>
  <circle cx="23" cy="16" r="1.2" fill="#28c840"/>
</svg>)";
    QImage img(w, h, QImage::Format_ARGB32_Premultiplied);
    img.fill(Qt::transparent);
    QSvgRenderer renderer(kFallbackSvg);
    QPainter p(&img);
    p.setRenderHint(QPainter::Antialiasing, true);
    renderer.render(&p);
    return img;
}
} // namespace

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

    if (img.isNull() && !ref.isEmpty()) {
        QIcon icon = QIcon::fromTheme(ref);
        if (!icon.isNull()) {
            const QPixmap pm = icon.pixmap(w, h);
            if (!pm.isNull()) img = pm.toImage();
        }
    }

    if (img.isNull()) {
        img = renderFallbackAppIcon(w, h);
    }

    if (size) *size = img.size();
    return img;
}
