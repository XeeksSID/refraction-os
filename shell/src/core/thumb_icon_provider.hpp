#pragma once
#include <QQuickImageProvider>

class ThumbnailManager;

class ThumbIconProvider : public QQuickImageProvider {
public:
    explicit ThumbIconProvider(ThumbnailManager* mgr);
    QImage requestImage(const QString& id, QSize* size, const QSize& requestedSize) override;

private:
    ThumbnailManager* mgr_;
};
