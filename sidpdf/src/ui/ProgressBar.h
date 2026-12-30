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
        setMinimum(0);
        setMaximum(0);
        setValue(0);
        setTextVisible(true);
        setFormat("Page: 0 / 0");
        setCursor(Qt::PointingHandCursor);
        setToolTip("Click or press Ctrl+G to jump to a page");
        setStyle(QStyleFactory::create("Fusion"));
    }

    void updateProgress(int currentPage, int totalPages) {
        if (totalPages < 1) {
            setMinimum(0);
            setMaximum(0);
            setValue(0);
            setFormat("Page: 0 / 0");
        } else {
            setMinimum(0);
            setMaximum(totalPages - 1);
            setValue(qMax(currentPage - 1, 0));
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
