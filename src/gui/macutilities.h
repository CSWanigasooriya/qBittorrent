/*
 * Bittorrent Client using Qt and libtorrent.
 * Copyright (C) 2017  Brian Kendall <brian@briankendall.net>
 *
 * This program is free software; you can redistribute it and/or
 * modify it under the terms of the GNU General Public License
 * as published by the Free Software Foundation; either version 2
 * of the License, or (at your option) any later version.
 *
 * This program is distributed in the hope that it will be useful,
 * but WITHOUT ANY WARRANTY; without even the implied warranty of
 * MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
 * GNU General Public License for more details.
 *
 * You should have received a copy of the GNU General Public License
 * along with this program; if not, write to the Free Software
 * Foundation, Inc., 51 Franklin Street, Fifth Floor, Boston, MA  02110-1301, USA.
 *
 * In addition, as a special exception, the copyright holders give permission to
 * link this program with the OpenSSL project's "OpenSSL" library (or with
 * modified versions of it that use the same license as the "OpenSSL" library),
 * and distribute the linked executables. You must obey the GNU General Public
 * License in all respects for all of the code used other than "OpenSSL".  If you
 * modify file(s), you may extend this exception to your version of the file(s),
 * but you are not obligated to do so. If you do not wish to do so, delete this
 * exception statement from your version.
 */

#pragma once

#include <objc/objc.h>

#include <QtGlobal>
#include <QMargins>

#include "base/pathfwd.h"

class QAbstractItemView;
class QGroupBox;
class QHeaderView;
class QLabel;
class QMenu;
class QToolButton;
class QPixmap;
class QSize;
class QString;
class QWidget;

namespace MacUtils
{
    QPixmap pixmapForExtension(const QString &ext, const QSize &size);
    void overrideDockClickHandler(bool (*dockClickHandler)(id, SEL, ...));
    void askForNotificationPermission();
    void displayNotification(const QString &title, const QString &message);
    void openFiles(const PathList &pathList);

    bool isMagnetLinkAssocSet();
    void setMagnetLinkAssoc();
    bool isTorrentFileAssocSet();
    void setTorrentFileAssoc();

    QString badgeLabelText();
    void setBadgeLabelText(const QString &text);

    void setupWindowMenu(QMenu *windowMenu);

    // Makes the window background translucent and places a native blur material behind the Qt content.
    // Widgets that should stay solid must paint their own background.
    void enableTranslucentBackdrop(QWidget *window);

    // A short, soft vertical line centered in the height of its parent, for toolbars and status bars
    QWidget *makeSoftSeparator(QWidget *parent, int width, int lineHeight);

    // Wraps the widget in a container that shows it as a card with rounded corners. The window
    // behind it has to be translucent (see above), because the corners are cut out of the content.
    QWidget *makeRoundedCard(QWidget *content, qreal radius, const QMargins &margins);

    // Gives the items of the list more room and draws the selection and the item under the mouse
    // as rounded, translucent shapes.
    void applySidebarListStyle(QAbstractItemView *view);

    // The native style lays out checkboxes, buttons and fields by their visible rectangle, which is smaller than the widget.
    // Neighbouring rows then touch, so make a dialog's layouts use the full widget size instead
    void useFullLayoutRects(QWidget *dialog);

    // Shows the group box as a rounded card with a semibold title, like the boxes of the dialogs
    void styleCardGroupBox(QGroupBox *box);

    // Shows the label in a softer color than normal text, so it stands apart from the value next to it.
    // The color follows the appearance of the system.
    void dimLabel(QLabel *label);

    // Applies the modern look to the lists and tables of every dialog when it is first shown: flat
    // headers and roomier rows. Call it once, before the dialogs are created.
    void installDialogStyling();

    // Draws the header as flat text over the view with a hairline underneath, instead of a
    // bordered button with separators between sections.
    void applyFlatHeaderStyle(QHeaderView *header);

    // Vertically centers the small arrow of a tool button that has a menu, which is drawn at the
    // bottom of the button by default.
    void centerMenuIndicator(QToolButton *button);
}
