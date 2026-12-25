// SPDX-License-Identifier: MIT
// Stands in for the class of the same name in libkworkspace, preloaded into plasmashell by tools/plasma-host.sh.
// The real one gets the order of the screens from KWin through Wayland only; on an X server without KWin it stays
// empty, and plasmashell shows no desktop while the order does not name every screen (shell/screenpool.cpp).
// This one gives the order in which Qt lists the screens. Built by flake.nix.
#include <outputorderwatcher.h>

#include <QGuiApplication>
#include <QScreen>
#include <QStringList>
#include <QTimer>

class OutputOrderWatcherPrivate
{
};

OutputOrderWatcher::OutputOrderWatcher(QObject *parent)
    : QObject(parent)
{
    QTimer::singleShot(0, this, [this] {
        Q_EMIT outputOrderChanged(outputOrder());
    });
}

OutputOrderWatcher::~OutputOrderWatcher() = default;

QStringList OutputOrderWatcher::outputOrder() const
{
    QStringList names;
    for (const QScreen *screen : qGuiApp->screens())
        names << screen->name();
    return names;
}
