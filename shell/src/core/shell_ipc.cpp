#include "core/shell_ipc.hpp"
#include <QDir>
#include <QLocalSocket>

ShellIpc::ShellIpc(QObject* parent) : QObject(parent) {
    const QString runDir = qEnvironmentVariable("XDG_RUNTIME_DIR", QStringLiteral("/tmp"));
    const QString sockPath = QDir(runDir).filePath(QStringLiteral("refraction-shell.sock"));
    QLocalServer::removeServer(sockPath);

    connect(&server_, &QLocalServer::newConnection, this, [this]() {
        while (auto* sock = server_.nextPendingConnection()) {
            connect(sock, &QLocalSocket::readyRead, this, [this, sock]() {
                const auto lines = QString::fromUtf8(sock->readAll()).split('\n', Qt::SkipEmptyParts);
                for (const auto& ln : lines) handleLine(ln.trimmed());
            });
            connect(sock, &QLocalSocket::disconnected, sock, &QObject::deleteLater);
        }
    });
    server_.listen(sockPath);
}

void ShellIpc::handleLine(const QString& line) {
    const auto parts = line.split(' ', Qt::SkipEmptyParts);
    if (parts.isEmpty()) return;
    if (parts[0] == "osd" && parts.size() >= 3) {
        const QString kind = parts[1];
        const int pct = parts[2].toInt();
        const bool muted = (parts.size() >= 4 && parts[3] == "1");
        emit osdTriggered(kind, pct, muted);
        return;
    }
    emit commandReceived(line);
}
