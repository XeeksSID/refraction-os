#pragma once
#include <QByteArray>
#include <QHash>
#include <QLocalServer>
#include <QLocalSocket>
#include <QObject>
#include <QString>

class ShellIpc : public QObject {
    Q_OBJECT
public:
    explicit ShellIpc(QObject* parent = nullptr);

signals:
    void osdTriggered(const QString& kind, int percent, bool muted);
    void clipboardHexReceived(const QString& hexPayload);
    void clipboardImageReceived(const QString& imgPath);
    void commandReceived(const QString& command);

private:
    void handleLine(const QString& line);
    QLocalServer server_;
    QHash<QLocalSocket*, QByteArray> buffers_;
};
