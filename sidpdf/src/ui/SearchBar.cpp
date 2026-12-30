#include "SearchBar.h"
#include "IconButton.h"
#include "RefractionTheme.h"

#include <QEvent>
#include <QGraphicsDropShadowEffect>
#include <QHBoxLayout>
#include <QKeyEvent>
#include <QLabel>
#include <QLineEdit>
#include <QPushButton>
#include <QTimer>

SearchBar::SearchBar(QWidget *parent)
    : QWidget(parent) {
    setObjectName("SearchBar");
    setAttribute(Qt::WA_StyledBackground, true);
    setFixedHeight(40);
    setMinimumWidth(370);

    auto *shadow = new QGraphicsDropShadowEffect(this);
    shadow->setBlurRadius(14);
    shadow->setXOffset(0);
    shadow->setYOffset(3);
    shadow->setColor(QColor(0, 0, 0, 120));
    setGraphicsEffect(shadow);

    auto *layout = new QHBoxLayout(this);
    layout->setContentsMargins(8, 4, 8, 4);
    layout->setSpacing(5);

    m_input = new QLineEdit(this);
    m_input->setPlaceholderText("Find in PDF...");
    m_input->setClearButtonEnabled(true);
    m_input->setMinimumWidth(165);
    m_input->installEventFilter(this);
    layout->addWidget(m_input, 1);

    m_statusLabel = new QLabel("", this);
    m_statusLabel->setMinimumWidth(64);
    m_statusLabel->setAlignment(Qt::AlignCenter);
    layout->addWidget(m_statusLabel);

    m_caseBtn = new QPushButton("Aa", this);
    m_caseBtn->setObjectName("compactBtn");
    m_caseBtn->setCheckable(true);
    m_caseBtn->setFixedSize(28, 26);
    m_caseBtn->setToolTip("Match Case");
    m_caseBtn->setCursor(Qt::PointingHandCursor);
    layout->addWidget(m_caseBtn);

    m_prevBtn = new QPushButton(QString::fromUtf8("\xE2\x96\xB2"), this);
    m_prevBtn->setObjectName("compactBtn");
    m_prevBtn->setFixedSize(26, 26);
    m_prevBtn->setToolTip("Previous Match (Shift+Enter / Shift+F3)");
    m_prevBtn->setCursor(Qt::PointingHandCursor);
    layout->addWidget(m_prevBtn);

    m_nextBtn = new QPushButton(QString::fromUtf8("\xE2\x96\xBC"), this);
    m_nextBtn->setObjectName("compactBtn");
    m_nextBtn->setFixedSize(26, 26);
    m_nextBtn->setToolTip("Next Match (Enter / F3)");
    m_nextBtn->setCursor(Qt::PointingHandCursor);
    layout->addWidget(m_nextBtn);

    m_closeBtn = new IconButton("close", QSize(15, 15), this);
    m_closeBtn->setFixedSize(26, 26);
    m_closeBtn->setToolTip("Close (Esc)");
    layout->addWidget(m_closeBtn);

    m_debounce = new QTimer(this);
    m_debounce->setSingleShot(true);
    m_debounce->setInterval(160);

    connect(m_debounce, &QTimer::timeout, this, &SearchBar::triggerSearchNow);
    connect(m_input, &QLineEdit::textChanged, this, [this]() { m_debounce->start(); });
    connect(m_caseBtn, &QPushButton::toggled, this, &SearchBar::triggerSearchNow);
    connect(m_prevBtn, &QPushButton::clicked, this, &SearchBar::prevRequested);
    connect(m_nextBtn, &QPushButton::clicked, this, &SearchBar::nextRequested);
    connect(m_closeBtn, &QPushButton::clicked, this, &SearchBar::closeRequested);

    hide();
}

void SearchBar::openAndFocus() {
    show();
    raise();
    m_input->setFocus();
    m_input->selectAll();
}

QString SearchBar::queryText() const {
    return m_input->text();
}

bool SearchBar::caseSensitive() const {
    return m_caseBtn->isChecked();
}

void SearchBar::setSearching() {
    m_statusLabel->setStyleSheet(
        QString("color: %1; font-size: 12px; background: transparent;").arg(RefractionTheme::instance().sub.name()));
    m_statusLabel->setText("...");
}

void SearchBar::setMatchStatus(int currentOneBased, int totalMatches, bool hasQuery) {
    if (!hasQuery) {
        m_statusLabel->setText("");
        return;
    }
    if (totalMatches <= 0) {
        m_statusLabel->setStyleSheet("color: #ff5f57; font-size: 12px; font-weight: bold; background: transparent;");
        m_statusLabel->setText("0 / 0");
    } else {
        m_statusLabel->setStyleSheet(
            QString("color: %1; font-size: 12px; background: transparent;").arg(RefractionTheme::instance().fg.name()));
        m_statusLabel->setText(QString("%1 / %2").arg(currentOneBased).arg(totalMatches));
    }
}

void SearchBar::triggerSearchNow() {
    emit searchRequested(m_input->text(), m_caseBtn->isChecked());
}

bool SearchBar::eventFilter(QObject *obj, QEvent *event) {
    if (obj == m_input && event->type() == QEvent::KeyPress) {
        auto *ke = static_cast<QKeyEvent *>(event);
        if (ke->key() == Qt::Key_Escape) {
            emit closeRequested();
            return true;
        }
        if (ke->key() == Qt::Key_Return || ke->key() == Qt::Key_Enter) {
            if (m_debounce->isActive()) {
                m_debounce->stop();
                triggerSearchNow();
            } else if (ke->modifiers() & Qt::ShiftModifier) {
                emit prevRequested();
            } else {
                emit nextRequested();
            }
            return true;
        }
    }
    return QWidget::eventFilter(obj, event);
}
