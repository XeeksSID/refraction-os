#include <LayerShellQt/Shell>
#include <QDir>
#include <QGuiApplication>
#include <QLocalServer>
#include <QLocalSocket>
#include <QQmlApplicationEngine>
#include <QQmlContext>
#include <QQuickStyle>

#include "bt_backend.hpp"
#include "theme_and_icons.hpp"
#include "wifi_backend.hpp"

class PanelController : public QObject {
    Q_OBJECT
    Q_PROPERTY(QString activeTab READ activeTab WRITE setActiveTab NOTIFY tabChanged)

public:
    explicit PanelController(const QString& initialTab, QObject* parent = nullptr)
        : QObject(parent), activeTab_(initialTab) {}

    QString activeTab() const { return activeTab_; }
    void setActiveTab(const QString& t) {
        if (t == activeTab_) return;
        activeTab_ = t;
        emit tabChanged();
    }

    void handleRemoteCommand(const QString& targetTab) {
        if (targetTab == activeTab_) {
            emit requestToggleClose();
        } else {
            setActiveTab(targetTab);
            emit requestBringUp();
        }
    }

signals:
    void tabChanged();
    void requestToggleClose();
    void requestBringUp();

private:
    QString activeTab_;
};

#include "main.moc"

int main(int argc, char* argv[]) {
    QString mode = QStringLiteral("wifi");
    if (argc >= 2) {
        const QString arg = QString::fromUtf8(argv[1]).toLower();
        if (arg.startsWith(QStringLiteral("bt")) || arg.startsWith(QStringLiteral("blue"))) {
            mode = QStringLiteral("bluetooth");
        }
    }

    const QString runDir = qEnvironmentVariable("XDG_RUNTIME_DIR", QStringLiteral("/tmp"));
    const QString sockPath = QDir(runDir).filePath(QStringLiteral("refraction-connectivity.sock"));

    // Single-instance toggle: if already open, signal running instance and exit cleanly
    {
        QLocalSocket probe;
        probe.connectToServer(sockPath);
        if (probe.waitForConnected(120)) {
            probe.write((mode + QStringLiteral("\n")).toUtf8());
            probe.flush();
            probe.waitForBytesWritten(120);
            probe.disconnectFromServer();
            return 0;
        }
    }

    LayerShellQt::Shell::useLayerShell();
    QQuickStyle::setStyle(QStringLiteral("Basic"));

    QGuiApplication app(argc, argv);
    app.setApplicationName(QStringLiteral("refraction-connectivity"));

    QLocalServer::removeServer(sockPath);
    QLocalServer server;
    PanelController controller(mode);
    QObject::connect(&server, &QLocalServer::newConnection, &app, [&server, &controller]() {
        while (auto* sock = server.nextPendingConnection()) {
            QObject::connect(sock, &QLocalSocket::readyRead, &controller, [sock, &controller]() {
                const QString cmd = QString::fromUtf8(sock->readAll()).trimmed();
                if (cmd == QStringLiteral("wifi") || cmd == QStringLiteral("bluetooth")) {
                    controller.handleRemoteCommand(cmd);
                }
            });
            QObject::connect(sock, &QLocalSocket::disconnected, sock, &QLocalSocket::deleteLater);
        }
    });
    server.listen(sockPath);

    ConnTheme theme;
    ConnLayer layer;
    WifiBackend wifi;
    BluetoothBackend bt;

    QQmlApplicationEngine engine;
    engine.addImageProvider(QStringLiteral("cicon"), new ConnIconProvider());

    auto* ctx = engine.rootContext();
    ctx->setContextProperty(QStringLiteral("Theme"), &theme);
    ctx->setContextProperty(QStringLiteral("Layer"), &layer);
    ctx->setContextProperty(QStringLiteral("Wifi"), &wifi);
    ctx->setContextProperty(QStringLiteral("Bt"), &bt);
    ctx->setContextProperty(QStringLiteral("Panel"), &controller);

    engine.load(QUrl(QStringLiteral("qrc:/qml/ConnectivityRoot.qml")));
    if (engine.rootObjects().isEmpty()) return 1;

    const int rc = app.exec();
    server.close();
    QLocalServer::removeServer(sockPath);
    return rc;
}
