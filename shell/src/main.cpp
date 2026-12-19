#include <LayerShellQt/Shell>
#include <QDebug>
#include <QGuiApplication>
#include <QIcon>
#include <QQmlApplicationEngine>
#include <QQmlContext>
#include <QQuickStyle>
#include <systemd/sd-daemon.h>

#include "core/app_icon_provider.hpp"
#include "core/app_registry.hpp"
#include "core/audio_backend.hpp"
#include "core/clipboard_store.hpp"
#include "core/control_backend.hpp"
#include "core/focus_store.hpp"
#include "core/launcher_backend.hpp"
#include "core/layer_bridge.hpp"
#include "core/notification_server.hpp"
#include "core/shell_ipc.hpp"
#include "core/svg_icon_provider.hpp"
#include "core/sysmon_backend.hpp"
#include "core/system_telemetry.hpp"
#include "core/theme_engine.hpp"
#include "core/thumb_icon_provider.hpp"
#include "core/thumbnail_manager.hpp"
#include "core/wayfire_ipc.hpp"

int main(int argc, char* argv[]) {
    LayerShellQt::Shell::useLayerShell();
    QQuickStyle::setStyle(QStringLiteral("Basic"));

    QGuiApplication app(argc, argv);
    app.setApplicationName(QStringLiteral("refraction-shell"));
    app.setApplicationVersion(QStringLiteral("2.9.7"));

    QIcon::setThemeName(QStringLiteral("Papirus-Dark"));
    QIcon::setFallbackThemeName(QStringLiteral("Adwaita"));

    ThemeEngine theme;
    WayfireIpcClient wayfire;
    ThumbnailManager thumbs(&wayfire);
    AppRegistry apps(&wayfire);
    LauncherBackend launcher(&wayfire);
    SystemMonitorBackend sysmon;
    ClipboardStore clip;
    ControlBackend control;
    NotificationServer notifs(&control);
    FocusStore focus;
    AudioBackend audio;
    SystemTelemetry telemetry;
    LayerBridge layerBridge;
    ShellIpc shellIpc;

    QObject::connect(&shellIpc, &ShellIpc::commandReceived, &theme, [&theme](const QString& cmd) {
        if (cmd == "reload-theme") theme.reload();
    });
    QObject::connect(&control, &ControlBackend::appearanceChanged, &theme, &ThemeEngine::reload);
    QObject::connect(&shellIpc, &ShellIpc::commandReceived, &wayfire, [&wayfire](const QString& cmd) {
        if (cmd == "show-desktop") wayfire.toggleShowDesktop();
    });
    QObject::connect(&shellIpc, &ShellIpc::commandReceived, &control, [&control](const QString& cmd) {
        if (cmd == "brightness up") control.adjustBrightness(8);
        else if (cmd == "brightness down") control.adjustBrightness(-8);
    });
    QObject::connect(&control, &ControlBackend::brightnessOsd, &shellIpc, [&shellIpc](int pct) {
        emit shellIpc.osdTriggered(QStringLiteral("brightness"), pct, false);
    });
    QObject::connect(&shellIpc, &ShellIpc::clipboardHexReceived, &clip, &ClipboardStore::pushHexPayload);
    QObject::connect(&shellIpc, &ShellIpc::clipboardImageReceived, &clip, &ClipboardStore::pushImagePath);
    QObject::connect(&launcher, &LauncherBackend::toastRequested, &notifs, [&notifs](const QString& title, const QString& body) {
        notifs.handleNotify(QStringLiteral("Refraction OS"), 0, title, body, 2200);
    });

    QQmlApplicationEngine engine;
    engine.addImageProvider(QStringLiteral("icon"), new SvgIconProvider());
    engine.addImageProvider(QStringLiteral("appicon"), new AppIconProvider());
    engine.addImageProvider(QStringLiteral("thumb"), new ThumbIconProvider(&thumbs));

    auto* ctx = engine.rootContext();
    ctx->setContextProperty(QStringLiteral("Theme"), &theme);
    ctx->setContextProperty(QStringLiteral("Wayfire"), &wayfire);
    ctx->setContextProperty(QStringLiteral("Thumbs"), &thumbs);
    ctx->setContextProperty(QStringLiteral("Apps"), &apps);
    ctx->setContextProperty(QStringLiteral("Launcher"), &launcher);
    ctx->setContextProperty(QStringLiteral("SysMon"), &sysmon);
    ctx->setContextProperty(QStringLiteral("Clip"), &clip);
    ctx->setContextProperty(QStringLiteral("Control"), &control);
    ctx->setContextProperty(QStringLiteral("Notifs"), &notifs);
    ctx->setContextProperty(QStringLiteral("Focus"), &focus);
    ctx->setContextProperty(QStringLiteral("Audio"), &audio);
    ctx->setContextProperty(QStringLiteral("Telemetry"), &telemetry);
    ctx->setContextProperty(QStringLiteral("Layer"), &layerBridge);
    ctx->setContextProperty(QStringLiteral("ShellIpc"), &shellIpc);

    engine.load(QUrl(QStringLiteral("qrc:/qml/ShellRoot.qml")));
    if (engine.rootObjects().isEmpty()) {
        qCritical() << "refraction-shell: failed to load qrc:/qml/ShellRoot.qml";
        return 1;
    }

    sd_notify(0, "READY=1");
    return app.exec();
}
