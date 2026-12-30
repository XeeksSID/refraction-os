#pragma once

#include "RefractionTheme.h"
#include <QPushButton>
#include <QSize>
#include <QString>

class IconButton : public QPushButton {
    Q_OBJECT
public:
    explicit IconButton(const QString &iconName, const QSize &iconSize, QWidget *parent = nullptr)
        : QPushButton(parent),
          m_iconName(iconName),
          m_px(qMax(16, qMax(iconSize.width(), iconSize.height()) * 2)) {
        setObjectName("iconButton");
        setIconSize(iconSize);
        setFlat(true);
        setCursor(Qt::PointingHandCursor);
        refreshIcon();
        connect(&RefractionTheme::instance(), &RefractionTheme::changed, this, &IconButton::refreshIcon);
    }

    void setIconName(const QString &name) {
        m_iconName = name;
        refreshIcon();
    }

private:
    void refreshIcon() {
        setIcon(RefractionTheme::instance().icon(m_iconName, QColor(), m_px));
    }

    QString m_iconName;
    int m_px = 48;
};
