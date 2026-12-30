#pragma once

#include <QWidget>

class IconButton;
class QLabel;
class QLineEdit;
class QPushButton;
class QTimer;

class SearchBar : public QWidget {
    Q_OBJECT
public:
    explicit SearchBar(QWidget *parent = nullptr);

    void openAndFocus();
    QString queryText() const;
    bool caseSensitive() const;
    void setSearching();
    void setMatchStatus(int currentOneBased, int totalMatches, bool hasQuery);

signals:
    void searchRequested(const QString &query, bool caseSensitive);
    void nextRequested();
    void prevRequested();
    void closeRequested();

protected:
    bool eventFilter(QObject *obj, QEvent *event) override;

private slots:
    void triggerSearchNow();

private:
    QLineEdit *m_input = nullptr;
    QLabel *m_statusLabel = nullptr;
    QPushButton *m_caseBtn = nullptr;
    QPushButton *m_prevBtn = nullptr;
    QPushButton *m_nextBtn = nullptr;
    IconButton *m_closeBtn = nullptr;
    QTimer *m_debounce = nullptr;
};
