#pragma once
#include <QObject>
#include <QString>
#include <QVariantList>

class FocusStore : public QObject {
    Q_OBJECT
    Q_PROPERTY(QVariantList tasks READ tasks NOTIFY tasksChanged)

public:
    explicit FocusStore(QObject* parent = nullptr);

    QVariantList tasks() const { return tasks_; }

    Q_INVOKABLE void toggleTask(int index);
    Q_INVOKABLE void addTask(const QString& text);
    Q_INVOKABLE void editTask(int index, const QString& text);
    Q_INVOKABLE void removeTask(int index);

signals:
    void tasksChanged();

private:
    void load();
    void save();

    QString path_;
    QVariantList tasks_;
};
