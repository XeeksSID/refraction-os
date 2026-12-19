#pragma once
#include <QLocalServer>
#include <QObject>
#include <QString>

class ShellIpc : public QObject {
    Q_OBJECT
public:
    explicit ShellIpc(QObject* parent = nullptr);

signals:
    void osdTriggered(const QString& kind, int percent, bool muted);
    void commandReceived(const QString& command);

private:
    void handleLine(const QString& line);
    QLocalServer server_;
};
