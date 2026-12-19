#include <LayerShellQt/Shell>
#include <QDBusConnection>
#include <QDBusInterface>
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
#include "core/focus_store.hpp"
#include "core/launcher_backend.hpp"
#include "core/layer_bridge.hpp"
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
    app.setApplicationVersion(QStringLiteral("2.9.0"));

    QIcon::setThemeName(QStringLiteral("Papirus-Dark"));
    QIcon::setFallbackThemeName(QStringLiteral("Adwaita"));

    ThemeEngine theme;
    WayfireIpcClient wayfire;
    ThumbnailManager thumbs(&wayfire);
    AppRegistry apps(&wayfire);
    LauncherBackend launcher(&wayfire);
    SystemMonitorBackend sysmon;
    ClipboardStore clip;
    FocusStore focus;
    AudioBackend audio;
    SystemTelemetry telemetry;
    LayerBridge layerBridge;
    ShellIpc shellIpc;

    QObject::connect(&shellIpc, &ShellIpc::commandReceived, &theme, [&theme](const QString& cmd) {
        if (cmd == "reload-theme") theme.reload();
    });
    QObject::connect(&shellIpc, &ShellIpc::commandReceived, &wayfire, [&wayfire](const QString& cmd) {
        if (cmd == "show-desktop") wayfire.toggleShowDesktop();
    });
    QObject::connect(&shellIpc, &ShellIpc::clipboardHexReceived, &clip, &ClipboardStore::pushHexPayload);
    QObject::connect(&shellIpc, &ShellIpc::clipboardImageReceived, &clip, &ClipboardStore::pushImagePath);

    QObject::connect(&launcher, &LauncherBackend::toastRequested, &app, [](const QString& title, const QString& body) {
        QDBusInterface notif(
            QStringLiteral("org.freedesktop.Notifications"),
            QStringLiteral("/org/freedesktop/Notifications"),
            QStringLiteral("org.freedesktop.Notifications"),
            QDBusConnection::sessionBus());
        if (notif.isValid()) {
            notif.asyncCall(QStringLiteral("Notify"), QStringLiteral("Refraction OS"),
                            static_cast<uint>(0), QString(), title, body, QStringList(), QVariantMap(), 2200);
        }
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
