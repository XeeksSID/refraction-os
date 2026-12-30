#pragma once

#include <QColor>
#include <QFileSystemWatcher>
#include <QIcon>
#include <QObject>
#include <QPalette>
#include <QString>

class RefractionTheme : public QObject {
    Q_OBJECT
public:
    static RefractionTheme &instance();

    bool isLight = false;
    QColor accent{"#73a9c6"};
    QColor bg{"#131922"};
    QColor panel{"#151b24"};
    QColor surface{"#1a222e"};
    QColor fg{"#e2e8f0"};
    QColor sub{"#94a3b8"};
    QColor border{"#263142"};

    QIcon icon(const QString &name, const QColor &tint = QColor(), int px = 32) const;
    QPalette palette() const;
    QString appStyleSheet() const;

signals:
    void changed();

private:
    RefractionTheme();
    void ensureWatch();
    void reload();

    QString m_path;
    QFileSystemWatcher m_watcher;
};
