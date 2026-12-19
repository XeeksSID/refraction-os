#include "core/layer_bridge.hpp"
#include <LayerShellQt/Window>
#include <QMargins>
#include <QRegion>

void LayerBridge::configure(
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
    const QString& scope) {
    if (!win) return;
    auto* lw = LayerShellQt::Window::get(win);
    if (!lw) return;

    if (layer == "background") lw->setLayer(LayerShellQt::Window::LayerBackground);
    else if (layer == "bottom") lw->setLayer(LayerShellQt::Window::LayerBottom);
    else if (layer == "overlay") lw->setLayer(LayerShellQt::Window::LayerOverlay);
    else lw->setLayer(LayerShellQt::Window::LayerTop);

    LayerShellQt::Window::Anchors anchors;
    if (anchorTop) anchors |= LayerShellQt::Window::AnchorTop;
    if (anchorBottom) anchors |= LayerShellQt::Window::AnchorBottom;
    if (anchorLeft) anchors |= LayerShellQt::Window::AnchorLeft;
    if (anchorRight) anchors |= LayerShellQt::Window::AnchorRight;
    lw->setAnchors(anchors);

    lw->setExclusiveZone(exclusiveZone);
    lw->setMargins(QMargins(marginLeft, marginTop, marginRight, marginBottom));

    if (keyboardMode == "exclusive") lw->setKeyboardInteractivity(LayerShellQt::Window::KeyboardInteractivityExclusive);
    else if (keyboardMode == "ondemand") lw->setKeyboardInteractivity(LayerShellQt::Window::KeyboardInteractivityOnDemand);
    else lw->setKeyboardInteractivity(LayerShellQt::Window::KeyboardInteractivityNone);

    if (!scope.isEmpty()) lw->setScope(scope);
}

void LayerBridge::setMargins(QQuickWindow* win, int top, int bottom, int left, int right) {
    if (!win) return;
    if (auto* lw = LayerShellQt::Window::get(win)) {
        lw->setMargins(QMargins(left, top, right, bottom));
        win->requestUpdate();
    }
}

void LayerBridge::setClickThrough(QQuickWindow* win, bool clickThrough) {
    if (!win) return;
    win->setFlag(Qt::WindowTransparentForInput, clickThrough);
    if (clickThrough) {
        win->setMask(QRegion(-1, -1, 1, 1));
    } else {
        win->setMask(QRegion());
    }
}

void LayerBridge::setInputRect(QQuickWindow* win, int x, int y, int w, int h) {
    if (!win) return;
    win->setMask(QRegion(x, y, qMax(1, w), qMax(1, h)));
}

void LayerBridge::clearInputMask(QQuickWindow* win) {
    if (!win) return;
    win->setMask(QRegion());
}
