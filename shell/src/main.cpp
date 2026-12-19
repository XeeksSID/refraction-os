#include <LayerShellQt/Shell>
#include <QGuiApplication>
#include <QQmlApplicationEngine>
#include <QQmlContext>
#include <QQuickStyle>
#include <systemd/sd-daemon.h>

#include "core/audio_backend.hpp"
#include "core/layer_bridge.hpp"
#include "core/shell_ipc.hpp"
#include "core/system_telemetry.hpp"
#include "core/theme_engine.hpp"
#include "core/wayfire_ipc.hpp"

int main(int argc, char* argv[]) {
    LayerShellQt::Shell::useLayerShell();
    QQuickStyle::setStyle(QStringLiteral("Basic"));

    QGuiApplication app(argc, argv);
    app.setApplicationName(QStringLiteral("refraction-shell"));
    app.setApplicationVersion(QStringLiteral("3.0.0"));

    ThemeEngine theme;
    WayfireIpcClient wayfire;
    AudioBackend audio;
    SystemTelemetry telemetry;
    LayerBridge layerBridge;
    ShellIpc shellIpc;

    QObject::connect(&shellIpc, &ShellIpc::commandReceived, &theme, [&theme](const QString& cmd) {
        if (cmd == "reload-theme") theme.reload();
    });

    QQmlApplicationEngine engine;
    auto* ctx = engine.rootContext();
    ctx->setContextProperty(QStringLiteral("Theme"), &theme);
    ctx->setContextProperty(QStringLiteral("Wayfire"), &wayfire);
    ctx->setContextProperty(QStringLiteral("Audio"), &audio);
    ctx->setContextProperty(QStringLiteral("Telemetry"), &telemetry);
    ctx->setContextProperty(QStringLiteral("Layer"), &layerBridge);
    ctx->setContextProperty(QStringLiteral("ShellIpc"), &shellIpc);

    engine.load(QUrl(QStringLiteral("qrc:/qml/ShellRoot.qml")));
    if (engine.rootObjects().isEmpty()) return 1;

    sd_notify(0, "READY=1");
    return app.exec();
}
