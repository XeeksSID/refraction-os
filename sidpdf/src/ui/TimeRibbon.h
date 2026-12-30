#pragma once

#include <QLineEdit>
#include <QWidget>

class IconButton;
class QHBoxLayout;
class QLabel;
class QPropertyAnimation;
class QTimer;

class TimerWidget : public QWidget {
    Q_OBJECT
public:
    explicit TimerWidget(QWidget *parent = nullptr);

protected:
    bool eventFilter(QObject *obj, QEvent *event) override;

private slots:
    void toggleTimer();
    void tick();
    void finishEdit();

private:
    static QString formatTime(int seconds);
    void updateLabelStyle();
    void startEdit();

    int m_remainingSeconds = 600;
    bool m_running = false;
    QHBoxLayout *m_layout = nullptr;
    IconButton *m_playPauseBtn = nullptr;
    QLabel *m_timeLabel = nullptr;
    QLineEdit *m_edit = nullptr;
    QTimer *m_timer = nullptr;
};

class StopwatchWidget : public QWidget {
    Q_OBJECT
public:
    explicit StopwatchWidget(QWidget *parent = nullptr);

protected:
    bool eventFilter(QObject *obj, QEvent *event) override;

private slots:
    void toggleStopwatch();
    void tick();

private:
    static QString formatTime(int seconds);
    void updateLabelStyle();

    int m_elapsedSeconds = 0;
    bool m_running = false;
    QHBoxLayout *m_layout = nullptr;
    IconButton *m_playPauseBtn = nullptr;
    QLabel *m_timeLabel = nullptr;
    QTimer *m_timer = nullptr;
};

class TimeRibbon : public QWidget {
    Q_OBJECT
public:
    explicit TimeRibbon(QWidget *parent = nullptr);
    void setTimerVisible(bool visible);
    void setStopwatchVisible(bool visible);

private:
    void applyTheme();
    void rebuildLayout();
    void animateHeight(int targetHeight);

    QHBoxLayout *m_layout = nullptr;
    QPropertyAnimation *m_anim = nullptr;
    TimerWidget *m_timerWidget = nullptr;
    StopwatchWidget *m_stopwatchWidget = nullptr;
    QLabel *m_separator = nullptr;
};
