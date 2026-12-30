#include "TimeRibbon.h"
#include "IconButton.h"
#include "RefractionTheme.h"

#include <QApplication>
#include <QEasingCurve>
#include <QEvent>
#include <QFont>
#include <QHBoxLayout>
#include <QLabel>
#include <QPropertyAnimation>
#include <QRegularExpression>
#include <QRegularExpressionValidator>
#include <QStringList>
#include <QTimer>

TimerWidget::TimerWidget(QWidget *parent)
    : QWidget(parent) {
    setStyleSheet("background: transparent; border: none;");

    m_layout = new QHBoxLayout(this);
    m_layout->setContentsMargins(0, 0, 0, 0);
    m_layout->setSpacing(6);

    m_playPauseBtn = new IconButton("play", QSize(16, 16), this);
    m_playPauseBtn->setCheckable(true);
    m_playPauseBtn->setFixedSize(24, 24);
    connect(m_playPauseBtn, &QPushButton::clicked, this, &TimerWidget::toggleTimer);
    m_layout->addWidget(m_playPauseBtn);

    m_timeLabel = new QLabel(formatTime(m_remainingSeconds), this);
    m_timeLabel->setFont(QFont("JetBrains Mono", 12, QFont::Bold));
    m_timeLabel->setToolTip("Double-click to set countdown (HH:MM:SS)");
    m_timeLabel->setCursor(Qt::IBeamCursor);
    m_timeLabel->installEventFilter(this);
    updateLabelStyle();
    m_layout->addWidget(m_timeLabel);

    connect(&RefractionTheme::instance(), &RefractionTheme::changed, this, &TimerWidget::updateLabelStyle);

    m_timer = new QTimer(this);
    m_timer->setInterval(1000);
    connect(m_timer, &QTimer::timeout, this, &TimerWidget::tick);
}

QString TimerWidget::formatTime(int seconds) {
    int hrs = seconds / 3600;
    int mins = (seconds % 3600) / 60;
    int secs = seconds % 60;
    return QString("%1:%2:%3")
        .arg(hrs, 2, 10, QChar('0'))
        .arg(mins, 2, 10, QChar('0'))
        .arg(secs, 2, 10, QChar('0'));
}

void TimerWidget::updateLabelStyle() {
    const char *okColor = RefractionTheme::instance().isLight ? "#16a34a" : "#28c840";
    const char *color = (m_remainingSeconds < 300) ? "#ff5f57" : okColor;
    m_timeLabel->setStyleSheet(
        QString("color: %1; font-weight: bold; background: transparent; border: none;").arg(color)
    );
}

void TimerWidget::toggleTimer() {
    if (m_running) {
        m_running = false;
        m_timer->stop();
        m_playPauseBtn->setIconName("play");
        m_playPauseBtn->setChecked(false);
    } else {
        if (m_remainingSeconds <= 0) {
            m_playPauseBtn->setChecked(false);
            return;
        }
        m_running = true;
        m_playPauseBtn->setIconName("pause");
        m_playPauseBtn->setChecked(true);
        m_timer->start();
    }
}

void TimerWidget::tick() {
    if (m_remainingSeconds > 0) {
        --m_remainingSeconds;
        m_timeLabel->setText(formatTime(m_remainingSeconds));
        updateLabelStyle();
    }
    if (m_remainingSeconds <= 0) {
        m_timer->stop();
        m_running = false;
        m_playPauseBtn->setIconName("play");
        m_playPauseBtn->setChecked(false);
        QApplication::beep();
    }
}

bool TimerWidget::eventFilter(QObject *obj, QEvent *event) {
    if (obj == m_timeLabel && event->type() == QEvent::MouseButtonDblClick) {
        startEdit();
        return true;
    }
    return QWidget::eventFilter(obj, event);
}

void TimerWidget::startEdit() {
    if (m_edit) return;
    if (m_running) toggleTimer();

    m_edit = new QLineEdit(m_timeLabel->text(), this);
    m_edit->setFont(m_timeLabel->font());
    m_edit->setAlignment(Qt::AlignCenter);
    m_edit->setFixedWidth(96);
    m_edit->setInputMask("00:00:00;_");
    m_edit->setValidator(new QRegularExpressionValidator(
        QRegularExpression("^[0-9]{2}:[0-5][0-9]:[0-5][0-9]$"), m_edit));
    m_layout->replaceWidget(m_timeLabel, m_edit);
    m_timeLabel->hide();
    connect(m_edit, &QLineEdit::editingFinished, this, &TimerWidget::finishEdit);
    m_edit->setFocus();
    m_edit->selectAll();
}

void TimerWidget::finishEdit() {
    if (!m_edit) return;
    QLineEdit *editor = m_edit;
    m_edit = nullptr;
    editor->disconnect(this);

    const QString text = editor->text();
    if (!text.contains('_')) {
        const QStringList parts = text.split(':');
        if (parts.size() == 3) {
            int hrs = qBound(0, parts[0].toInt(), 99);
            int mins = qBound(0, parts[1].toInt(), 59);
            int secs = qBound(0, parts[2].toInt(), 59);
            m_remainingSeconds = hrs * 3600 + mins * 60 + secs;
            m_timeLabel->setText(formatTime(m_remainingSeconds));
            updateLabelStyle();
        }
    }

    m_layout->replaceWidget(editor, m_timeLabel);
    editor->deleteLater();
    m_timeLabel->show();
}

StopwatchWidget::StopwatchWidget(QWidget *parent)
    : QWidget(parent) {
    setStyleSheet("background: transparent; border: none;");

    m_layout = new QHBoxLayout(this);
    m_layout->setContentsMargins(0, 0, 0, 0);
    m_layout->setSpacing(6);

    m_playPauseBtn = new IconButton("play", QSize(16, 16), this);
    m_playPauseBtn->setCheckable(true);
    m_playPauseBtn->setFixedSize(24, 24);
    connect(m_playPauseBtn, &QPushButton::clicked, this, &StopwatchWidget::toggleStopwatch);
    m_layout->addWidget(m_playPauseBtn);

    m_timeLabel = new QLabel(formatTime(m_elapsedSeconds), this);
    m_timeLabel->setFont(QFont("JetBrains Mono", 12, QFont::Bold));
    m_timeLabel->setToolTip("Double-click to reset stopwatch");
    m_timeLabel->setCursor(Qt::PointingHandCursor);
    m_timeLabel->installEventFilter(this);
    updateLabelStyle();
    m_layout->addWidget(m_timeLabel);

    connect(&RefractionTheme::instance(), &RefractionTheme::changed, this, &StopwatchWidget::updateLabelStyle);

    m_timer = new QTimer(this);
    m_timer->setInterval(1000);
    connect(m_timer, &QTimer::timeout, this, &StopwatchWidget::tick);
}

void StopwatchWidget::updateLabelStyle() {
    const char *okColor = RefractionTheme::instance().isLight ? "#16a34a" : "#28c840";
    m_timeLabel->setStyleSheet(
        QString("color: %1; font-weight: bold; background: transparent; border: none;").arg(okColor)
    );
}

QString StopwatchWidget::formatTime(int seconds) {
    int hrs = seconds / 3600;
    int mins = (seconds % 3600) / 60;
    int secs = seconds % 60;
    return QString("%1:%2:%3")
        .arg(hrs, 2, 10, QChar('0'))
        .arg(mins, 2, 10, QChar('0'))
        .arg(secs, 2, 10, QChar('0'));
}

void StopwatchWidget::toggleStopwatch() {
    if (m_running) {
        m_running = false;
        m_timer->stop();
        m_playPauseBtn->setIconName("play");
        m_playPauseBtn->setChecked(false);
    } else {
        m_running = true;
        m_playPauseBtn->setIconName("pause");
        m_playPauseBtn->setChecked(true);
        m_timer->start();
    }
}

void StopwatchWidget::tick() {
    ++m_elapsedSeconds;
    m_timeLabel->setText(formatTime(m_elapsedSeconds));
}

bool StopwatchWidget::eventFilter(QObject *obj, QEvent *event) {
    if (obj == m_timeLabel && event->type() == QEvent::MouseButtonDblClick) {
        if (m_running) toggleStopwatch();
        m_elapsedSeconds = 0;
        m_timeLabel->setText(formatTime(0));
        return true;
    }
    return QWidget::eventFilter(obj, event);
}

TimeRibbon::TimeRibbon(QWidget *parent)
    : QWidget(parent) {
    setAttribute(Qt::WA_StyledBackground, true);
    setMaximumHeight(0);

    m_anim = new QPropertyAnimation(this, "maximumHeight", this);
    m_anim->setDuration(240);
    m_anim->setEasingCurve(QEasingCurve::InOutQuad);

    m_layout = new QHBoxLayout(this);
    m_layout->setContentsMargins(10, 2, 10, 2);
    m_layout->setSpacing(12);
    m_layout->setAlignment(Qt::AlignVCenter);

    m_separator = new QLabel("|", this);
    m_separator->setAlignment(Qt::AlignCenter);
    m_separator->hide();

    applyTheme();
    connect(&RefractionTheme::instance(), &RefractionTheme::changed, this, &TimeRibbon::applyTheme);
}

void TimeRibbon::applyTheme() {
    const auto &t = RefractionTheme::instance();
    setStyleSheet(QString("background-color: rgba(%1,%2,%3,0.16); border-bottom: 1px solid %4;")
                      .arg(t.accent.red())
                      .arg(t.accent.green())
                      .arg(t.accent.blue())
                      .arg(t.border.name()));
    m_separator->setStyleSheet(
        QString("color: %1; font-weight: bold; background: transparent; border: none;").arg(t.sub.name()));
}

void TimeRibbon::setTimerVisible(bool visible) {
    if (visible && !m_timerWidget) {
        m_timerWidget = new TimerWidget(this);
    } else if (!visible && m_timerWidget) {
        m_timerWidget->hide();
        m_timerWidget->deleteLater();
        m_timerWidget = nullptr;
    }
    rebuildLayout();
}

void TimeRibbon::setStopwatchVisible(bool visible) {
    if (visible && !m_stopwatchWidget) {
        m_stopwatchWidget = new StopwatchWidget(this);
    } else if (!visible && m_stopwatchWidget) {
        m_stopwatchWidget->hide();
        m_stopwatchWidget->deleteLater();
        m_stopwatchWidget = nullptr;
    }
    rebuildLayout();
}

void TimeRibbon::rebuildLayout() {
    while (QLayoutItem *item = m_layout->takeAt(0)) {
        if (item->widget() && item->widget() != m_separator) {
            item->widget()->setParent(this);
        }
        delete item;
    }

    if (m_timerWidget && m_stopwatchWidget) {
        m_layout->addStretch(1);
        m_layout->addWidget(m_timerWidget);
        m_layout->addStretch(1);
        m_layout->addWidget(m_separator);
        m_separator->show();
        m_layout->addStretch(1);
        m_layout->addWidget(m_stopwatchWidget);
        m_layout->addStretch(1);
        animateHeight(34);
    } else if (m_timerWidget) {
        m_separator->hide();
        m_layout->addStretch(1);
        m_layout->addWidget(m_timerWidget);
        m_layout->addStretch(1);
        animateHeight(34);
    } else if (m_stopwatchWidget) {
        m_separator->hide();
        m_layout->addStretch(1);
        m_layout->addWidget(m_stopwatchWidget);
        m_layout->addStretch(1);
        animateHeight(34);
    } else {
        m_separator->hide();
        animateHeight(0);
    }
}

void TimeRibbon::animateHeight(int targetHeight) {
    if (maximumHeight() == targetHeight) return;
    m_anim->stop();
    m_anim->setStartValue(maximumHeight());
    m_anim->setEndValue(targetHeight);
    m_anim->start();
}
