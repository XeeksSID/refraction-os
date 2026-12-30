#pragma once

#include <QMouseEvent>
#include <QProgressBar>
#include <QSizePolicy>
#include <QStyleFactory>

class PDFProgressBar : public QProgressBar {
    Q_OBJECT
public:
    explicit PDFProgressBar(QWidget *parent = nullptr)
        : QProgressBar(parent) {
        setSizePolicy(QSizePolicy::Expanding, QSizePolicy::Fixed);
        setFixedHeight(18);
        setRange(0, 1);
        setValue(0);
        setTextVisible(true);
        setFormat("No PDF open");
        setCursor(Qt::PointingHandCursor);
        setToolTip("Click or press Ctrl+G to jump to a page");
        setStyle(QStyleFactory::create("Fusion"));
    }

    void updateProgress(int currentPage, int totalPages) {
        if (totalPages < 1) {
            setRange(0, 1);
            setValue(0);
            setFormat("No PDF open");
        } else if (totalPages == 1) {
            setRange(0, 1);
            setValue(1);
            setFormat("Page: 1 / 1");
        } else {
            setRange(0, totalPages - 1);
            setValue(qBound(0, currentPage - 1, totalPages - 1));
            setFormat(QString("Page: %1 / %2").arg(currentPage).arg(totalPages));
        }
    }

signals:
    void jumpRequested();

protected:
    void mousePressEvent(QMouseEvent *event) override {
        if (event->button() == Qt::LeftButton) {
            emit jumpRequested();
            event->accept();
            return;
        }
        QProgressBar::mousePressEvent(event);
    }
};
