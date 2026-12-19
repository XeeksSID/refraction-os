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
    Q_PROPERTY(QColor glassTop READ glassTop NOTIFY changed)
    Q_PROPERTY(QColor glassBottom READ glassBottom NOTIFY changed)
    Q_PROPERTY(QColor glassModalTop READ glassModalTop NOTIFY changed)
    Q_PROPERTY(QColor glassModalBottom READ glassModalBottom NOTIFY changed)
    Q_PROPERTY(QColor specularTop READ specularTop NOTIFY changed)
    Q_PROPERTY(QColor shadowRim READ shadowRim NOTIFY changed)
    Q_PROPERTY(QColor scrim READ scrim NOTIFY changed)
    Q_PROPERTY(QColor cardBg READ cardBg NOTIFY changed)
    Q_PROPERTY(QColor cardHover READ cardHover NOTIFY changed)
    Q_PROPERTY(QColor inputBg READ inputBg NOTIFY changed)
    Q_PROPERTY(QColor border READ border NOTIFY changed)
    Q_PROPERTY(QColor fg READ fg NOTIFY changed)
    Q_PROPERTY(QColor sub READ sub NOTIFY changed)
    Q_PROPERTY(QColor ter READ ter NOTIFY changed)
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
    QColor glassTop() const { return glassTop_; }
    QColor glassBottom() const { return glassBottom_; }
    QColor glassModalTop() const { return glassModalTop_; }
    QColor glassModalBottom() const { return glassModalBottom_; }
    QColor specularTop() const { return specularTop_; }
    QColor shadowRim() const { return shadowRim_; }
    QColor scrim() const { return scrim_; }
    QColor cardBg() const { return cardBg_; }
    QColor cardHover() const { return cardHover_; }
    QColor inputBg() const { return inputBg_; }
    QColor border() const { return border_; }
    QColor fg() const { return fg_; }
    QColor sub() const { return sub_; }
    QColor ter() const { return ter_; }
    QColor winBg() const { return winBg_; }

    int durMicro() const { return 90; }
    int durExit() const { return 115; }
    int durEnter() const { return 167; }
    int durState() const { return 210; }
    double springSnappy() const { return 8.8; }
    double dampSnappy() const { return 0.74; }
    double springSheet() const { return 7.2; }
    double dampSheet() const { return 0.70; }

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
    QColor glassBg_{17, 23, 33, 224};
    QColor glassTop_{24, 32, 45, 224};
    QColor glassBottom_{13, 18, 26, 236};
    QColor glassModalTop_{22, 30, 42, 214};
    QColor glassModalBottom_{12, 17, 25, 228};
    QColor specularTop_{255, 255, 255, 220};
    QColor shadowRim_{0, 0, 0, 128};
    QColor scrim_{6, 10, 16, 72};
    QColor cardBg_{240, 245, 250, 18};
    QColor cardHover_{115, 169, 198, 52};
    QColor inputBg_{240, 245, 250, 26};
    QColor border_{240, 245, 250, 36};
    QColor fg_{244, 247, 251, 244};
    QColor sub_{216, 226, 238, 166};
    QColor ter_{198, 210, 224, 104};
    QColor winBg_{"#131922"};
};
