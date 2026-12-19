#pragma once
#include <QColor>
#include <QFileSystemWatcher>
#include <QObject>
#include <QString>

class ThemeEngine : public QObject {
    Q_OBJECT
    Q_PROPERTY(bool isLight READ isLight NOTIFY changed)
    Q_PROPERTY(bool showClock READ showClock NOTIFY changed)
    Q_PROPERTY(bool showFocus READ showFocus NOTIFY changed)
    Q_PROPERTY(double opacity READ opacity NOTIFY changed)
    Q_PROPERTY(int radius READ radius NOTIFY changed)
    Q_PROPERTY(QColor accent READ accent NOTIFY changed)
    Q_PROPERTY(QColor accentFg READ accentFg NOTIFY changed)
    Q_PROPERTY(QColor glassBg READ glassBg NOTIFY changed)
    Q_PROPERTY(QColor cardBg READ cardBg NOTIFY changed)
    Q_PROPERTY(QColor cardHover READ cardHover NOTIFY changed)
    Q_PROPERTY(QColor inputBg READ inputBg NOTIFY changed)
    Q_PROPERTY(QColor border READ border NOTIFY changed)
    Q_PROPERTY(QColor fg READ fg NOTIFY changed)
    Q_PROPERTY(QColor sub READ sub NOTIFY changed)
    Q_PROPERTY(QColor winBg READ winBg NOTIFY changed)

    // Unified Fluent 2 + macOS Core Animation Motion Tokens
    Q_PROPERTY(int durMicro READ durMicro CONSTANT)
    Q_PROPERTY(int durExit READ durExit CONSTANT)
    Q_PROPERTY(int durEnter READ durEnter CONSTANT)
    Q_PROPERTY(int durState READ durState CONSTANT)
    Q_PROPERTY(double springSnappy READ springSnappy CONSTANT)
    Q_PROPERTY(double dampSnappy READ dampSnappy CONSTANT)
    Q_PROPERTY(double springSheet READ springSheet CONSTANT)
    Q_PROPERTY(double dampSheet READ dampSheet CONSTANT)

public:
    explicit ThemeEngine(QObject* parent = nullptr);

    bool isLight() const { return isLight_; }
    bool showClock() const { return showClock_; }
    bool showFocus() const { return showFocus_; }
    double opacity() const { return opacity_; }
    int radius() const { return radius_; }
    QColor accent() const { return accent_; }
    QColor accentFg() const { return accentFg_; }
    QColor glassBg() const { return glassBg_; }
    QColor cardBg() const { return cardBg_; }
    QColor cardHover() const { return cardHover_; }
    QColor inputBg() const { return inputBg_; }
    QColor border() const { return border_; }
    QColor fg() const { return fg_; }
    QColor sub() const { return sub_; }
    QColor winBg() const { return winBg_; }

    int durMicro() const { return 90; }
    int durExit() const { return 125; }
    int durEnter() const { return 167; }
    int durState() const { return 210; }
    double springSnappy() const { return 8.5; }
    double dampSnappy() const { return 0.72; }
    double springSheet() const { return 6.8; }
    double dampSheet() const { return 0.65; }

    Q_INVOKABLE void reload();
    Q_INVOKABLE QString hex(const QColor& c) const { return c.name(QColor::HexRgb).mid(1); }

signals:
    void changed();

private:
    void ensureWatch();

    QFileSystemWatcher watcher_;
    QString themePath_;
    bool isLight_ = false;
    bool showClock_ = true;
    bool showFocus_ = true;
    double opacity_ = 0.84;
    int radius_ = 16;
    QColor accent_{"#73a9c6"};
    QColor accentFg_{"#0d131a"};
    QColor glassBg_{15, 21, 30, 232};
    QColor cardBg_{240, 244, 248, 18};
    QColor cardHover_{115, 169, 198, 52};
    QColor inputBg_{240, 244, 248, 24};
    QColor border_{240, 244, 248, 38};
    QColor fg_{"#e2e8f0"};
    QColor sub_{220, 227, 238, 180};
    QColor winBg_{"#131922"};
};
