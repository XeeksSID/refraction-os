#include <LayerShellQt/Shell>
#include <QGuiApplication>
#include <QQmlApplicationEngine>
#include <QQmlContext>
#include <QQuickStyle>

#include "wm_backend.hpp"

int main(int argc, char* argv[]) {
    LayerShellQt::Shell::useLayerShell();
    QQuickStyle::setStyle(QStringLiteral("Basic"));

    QGuiApplication app(argc, argv);
    app.setApplicationName(QStringLiteral("refraction-wm"));
    app.setApplicationVersion(QStringLiteral("3.0.7"));

    WmLayer layer;
    WmBackend wm;

    QQmlApplicationEngine engine;
    auto* ctx = engine.rootContext();
    ctx->setContextProperty(QStringLiteral("WmLayer"), &layer);
    ctx->setContextProperty(QStringLiteral("Wm"), &wm);

    engine.load(QUrl(QStringLiteral("qrc:/qml/WmRoot.qml")));
    if (engine.rootObjects().isEmpty()) return 1;
    return app.exec();
}
