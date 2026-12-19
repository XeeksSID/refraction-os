#pragma once
#include <QObject>
#include <QProcess>
#include <QString>
#include <QVariantList>

class ClipboardStore : public QObject {
    Q_OBJECT
    Q_PROPERTY(QVariantList items READ items NOTIFY itemsChanged)

public:
    explicit ClipboardStore(QObject* parent = nullptr);
    ~ClipboardStore() override;

    QVariantList items() const { return items_; }

    Q_INVOKABLE QVariantList search(const QString& query) const;
    Q_INVOKABLE void pushHexPayload(const QString& hexUtf8);
    Q_INVOKABLE void pushImagePath(const QString& imgPath);
    Q_INVOKABLE void selectById(int id);
    Q_INVOKABLE void removeById(int id);
    Q_INVOKABLE void clearAll();

signals:
    void itemsChanged();

private:
    void startTextWatcher();
    void startImageWatcher();
    void trimItems();

    QProcess textWatcher_;
    QProcess imageWatcher_;
    QVariantList items_;
    int nextId_ = 1;
};
