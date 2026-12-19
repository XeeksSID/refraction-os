#include "core/shell_ipc.hpp"
#include <QDir>

ShellIpc::ShellIpc(QObject* parent) : QObject(parent) {
    const QString runDir = qEnvironmentVariable("XDG_RUNTIME_DIR", QStringLiteral("/tmp"));
    const QString sockPath = QDir(runDir).filePath(QStringLiteral("refraction-shell.sock"));
    QLocalServer::removeServer(sockPath);

    connect(&server_, &QLocalServer::newConnection, this, [this]() {
        while (auto* sock = server_.nextPendingConnection()) {
            connect(sock, &QLocalSocket::readyRead, this, [this, sock]() {
                QByteArray& buf = buffers_[sock];
                buf.append(sock->readAll());
                qsizetype nl = buf.indexOf('\n');
                while (nl >= 0) {
                    const QString line = QString::fromUtf8(buf.left(nl)).trimmed();
                    buf.remove(0, nl + 1);
                    if (!line.isEmpty()) handleLine(line);
                    nl = buf.indexOf('\n');
                }
            });
            connect(sock, &QLocalSocket::disconnected, this, [this, sock]() {
                const QByteArray rem = buffers_.take(sock).trimmed();
                if (!rem.isEmpty()) handleLine(QString::fromUtf8(rem));
                sock->deleteLater();
            });
        }
    });
    server_.listen(sockPath);
}

void ShellIpc::handleLine(const QString& line) {
    if (line.startsWith(QStringLiteral("clip-hex "))) {
        emit clipboardHexReceived(line.mid(9).trimmed());
        return;
    }
    if (line.startsWith(QStringLiteral("clip-img "))) {
        emit clipboardImageReceived(line.mid(9).trimmed());
        return;
    }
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
