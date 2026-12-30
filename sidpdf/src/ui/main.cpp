#include "MainWindow.h"
#include "RefractionTheme.h"

#include <QApplication>
#include <QFont>

int main(int argc, char *argv[]) {
    QApplication app(argc, argv);
    app.setApplicationName("SidPDF");
    app.setDesktopFileName("sidpdf");
    app.setFont(QFont("Inter", 10));
    app.setStyleSheet(RefractionTheme::instance().appStyleSheet());

    MainWindow win;
    win.show();

    QStringList args = app.arguments().mid(1);
    if (!args.isEmpty()) {
        win.openFilesInTabs(args);
    }
    return app.exec();
}

#include "moc_RefractionTheme.cpp"
