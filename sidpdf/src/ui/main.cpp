#include "MainWindow.h"
#include "RefractionTheme.h"

#include <QApplication>
#include <QFont>
#include <QStyleFactory>

int main(int argc, char *argv[]) {
    QApplication app(argc, argv);
    app.setApplicationName("SidPDF");
    app.setDesktopFileName("sidpdf");
    app.setStyle(QStyleFactory::create("Fusion"));
    app.setFont(QFont("Inter", 10));
    app.setPalette(RefractionTheme::instance().palette());
    app.setStyleSheet(RefractionTheme::instance().appStyleSheet());

    MainWindow win;
    win.show();

    QStringList args = app.arguments().mid(1);
    if (!args.isEmpty()) {
        win.openFilesInTabs(args);
    }
    return app.exec();
}
