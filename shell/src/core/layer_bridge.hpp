#pragma once
#include <QObject>
#include <QQuickWindow>
#include <QString>

class LayerBridge : public QObject {
    Q_OBJECT
public:
    explicit LayerBridge(QObject* parent = nullptr) : QObject(parent) {}

    Q_INVOKABLE void configure(
        QQuickWindow* win,
        const QString& layer,
        bool anchorTop,
        bool anchorBottom,
        bool anchorLeft,
        bool anchorRight,
        int exclusiveZone,
        int marginTop,
        int marginBottom,
        int marginLeft,
        int marginRight,
        const QString& keyboardMode,
        const QString& scope);

    Q_INVOKABLE void setMargins(QQuickWindow* win, int top, int bottom, int left, int right);
    Q_INVOKABLE void setClickThrough(QQuickWindow* win, bool clickThrough);
    Q_INVOKABLE void setInputRect(QQuickWindow* win, int x, int y, int w, int h);
    Q_INVOKABLE void clearInputMask(QQuickWindow* win);
};
