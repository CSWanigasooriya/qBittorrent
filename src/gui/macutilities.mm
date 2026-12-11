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

#include "macutilities.h"

#import <Cocoa/Cocoa.h>
#import <Foundation/Foundation.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#import <UserNotifications/UserNotifications.h>
#include <objc/message.h>

#include <algorithm>

#include <QAbstractButton>
#include <QAbstractItemView>
#include <QAbstractSpinBox>
#include <QApplication>
#include <QCoreApplication>
#include <QComboBox>
#include <QDateTimeEdit>
#include <QDialog>
#include <QEvent>
#include <QFontMetrics>
#include <QGridLayout>
#include <QGroupBox>
#include <QHeaderView>
#include <QIcon>
#include <QLabel>
#include <QLayout>
#include <QLineEdit>
#include <QMenu>
#include <QPainter>
#include <QPainterPath>
#include <QPalette>
#include <QPixmap>
#include <QPlainTextEdit>
#include <QProxyStyle>
#include <QSize>
#include <QString>
#include <QStyleOption>
#include <QStyledItemDelegate>
#include <QTableView>
#include <QTextEdit>
#include <QTreeView>
#include <QToolButton>
#include <QWidget>

#include "base/logger.h"
#include "base/path.h"

QImage qt_mac_toQImage(CGImageRef image);

namespace
{
    // Transparent overlay that rounds the corners of the widget stacked beneath it. It clears the
    // pixels outside the rounded rectangle, so the translucent window material shows through.
    class RoundedCornerCutout final : public QWidget
    {
    public:
        RoundedCornerCutout(QWidget *parent, const qreal radius)
            : QWidget(parent)
            , m_radius {radius}
        {
            setAttribute(Qt::WA_TransparentForMouseEvents);
            setAttribute(Qt::WA_NoSystemBackground);
        }

    private:
        void paintEvent(QPaintEvent *) override
        {
            QPainterPath corners;
            corners.addRect(rect());

            QPainterPath card;
            card.addRoundedRect(rect(), m_radius, m_radius);

            QPainter painter {this};
            painter.setRenderHint(QPainter::Antialiasing);
            painter.setCompositionMode(QPainter::CompositionMode_Clear);
            painter.fillPath(corners.subtracted(card), Qt::transparent);
        }

        qreal m_radius = 0;
    };

    class SidebarItemDelegate final : public QStyledItemDelegate
    {
    public:
        using QStyledItemDelegate::QStyledItemDelegate;

    private:
        static constexpr int VERTICAL_PADDING = 2; // on each side of the item
        static constexpr int HORIZONTAL_PADDING = 8;

        QSize sizeHint(const QStyleOptionViewItem &option, const QModelIndex &index) const override
        {
            QSize size = QStyledItemDelegate::sizeHint(option, index);
            size.rheight() += (2 * VERTICAL_PADDING);
            return size;
        }

        void paint(QPainter *painter, const QStyleOptionViewItem &option, const QModelIndex &index) const override
        {
            QStyleOptionViewItem plainOption = option;
            plainOption.state &= ~(QStyle::State_Selected | QStyle::State_MouseOver | QStyle::State_HasFocus);
            plainOption.rect = option.rect.adjusted(HORIZONTAL_PADDING, 0, -HORIZONTAL_PADDING, 0);

            const bool isSelected = option.state & QStyle::State_Selected;
            const bool isHovered = option.state & QStyle::State_MouseOver;
            if (isSelected || isHovered)
            {
                QColor color = option.palette.color(QPalette::Text);
                color.setAlphaF(isSelected ? 0.18 : 0.08);

                painter->save();
                painter->setRenderHint(QPainter::Antialiasing);
                painter->setPen(Qt::NoPen);
                painter->setBrush(color);
                painter->drawRoundedRect(QRectF(option.rect).adjusted(3, 1, -3, -1), 8, 8);
                painter->restore();
            }

            QStyledItemDelegate::paint(painter, plainOption, index);
        }
    };
}

namespace
{
    bool isInsideComboBox(const QWidget *widget)
    {
        for (const QWidget *parent = widget->parentWidget(); parent; parent = parent->parentWidget())
        {
            if (qobject_cast<const QComboBox *>(parent))
                return true;
        }
        return false;
    }

    bool isPlainItemView(const QWidget *widget)
    {
        return qobject_cast<const QAbstractItemView *>(widget) && !qobject_cast<const QHeaderView *>(widget);
    }

    // More room around the text of the items of a list or table
    class RoomyItemViewStyle final : public QProxyStyle
    {
    public:
        explicit RoomyItemViewStyle(const QString &baseStyleKey)
            : QProxyStyle(baseStyleKey)
        {
        }

        int pixelMetric(const PixelMetric metric, const QStyleOption *option, const QWidget *widget) const override
        {
            // This is the margin on both sides of the item text
            const int value = QProxyStyle::pixelMetric(metric, option, widget);
            const bool isItemOption = qstyleoption_cast<const QStyleOptionViewItem *>(option);
            return ((metric == PM_FocusFrameHMargin) && (isItemOption || isPlainItemView(widget))) ? (value + 7) : value;
        }

        QSize sizeFromContents(const ContentsType type, const QStyleOption *option, const QSize &contentsSize
                , const QWidget *widget) const override
        {
            QSize size = QProxyStyle::sizeFromContents(type, option, contentsSize, widget);
            if ((type == CT_ItemViewItem) && isPlainItemView(widget))
                size.rheight() += 8;
            return size;
        }
    };

    // Section titles in bold, the base style draws them in the regular weight
    class BoldGroupTitleStyle final : public QProxyStyle
    {
        static constexpr int TITLE_TOP_INSET = 8;
        static constexpr int CONTENTS_INSET = 4;
        static constexpr int BOTTOM_GAP = 4; // between cards, the frame stops short of the bottom edge

    public:
        explicit BoldGroupTitleStyle(const QString &baseStyleKey)
            : QProxyStyle(baseStyleKey)
        {
        }

        void drawComplexControl(const ComplexControl control, const QStyleOptionComplex *option, QPainter *painter
                , const QWidget *widget) const override
        {
            const auto *groupOption = qstyleoption_cast<const QStyleOptionGroupBox *>(option);
            if ((control != CC_GroupBox) || !groupOption || groupOption->text.isEmpty())
            {
                QProxyStyle::drawComplexControl(control, option, painter, widget);
                return;
            }

            // The frame without a title, then the title on its own
            QStyleOptionGroupBox frameOption = *groupOption;
            frameOption.text.clear();
            frameOption.rect.adjust(0, 0, 0, -BOTTOM_GAP);
            frameOption.subControls &= ~SC_GroupBoxCheckBox;
            QProxyStyle::drawComplexControl(control, &frameOption, painter, widget);

            if (groupOption->subControls & SC_GroupBoxCheckBox)
            {
                QStyleOptionButton checkBoxOption;
                checkBoxOption.QStyleOption::operator=(*groupOption);
                checkBoxOption.rect = subControlRect(CC_GroupBox, groupOption, SC_GroupBoxCheckBox, widget);
                proxy()->drawPrimitive(PE_IndicatorCheckBox, &checkBoxOption, painter, widget);
            }

            QFont font = painter->font();
            font.setWeight(QFont::DemiBold);
            const QRect labelRect = subControlRect(CC_GroupBox, groupOption, SC_GroupBoxLabel, widget);
            painter->save();
            painter->setFont(font);
            painter->setPen(groupOption->palette.color(QPalette::WindowText));
            painter->drawText(labelRect, (Qt::AlignLeft | Qt::AlignVCenter | Qt::TextHideMnemonic), groupOption->text);
            painter->restore();
        }

        // How far the first item of the title row moves so that it lines up with the content of the box
        int titleShift(const QStyleOptionGroupBox *groupOption, const QWidget *widget) const
        {
            const QRect contents = subControlRect(CC_GroupBox, groupOption, SC_GroupBoxContents, widget);
            const int layoutMargin = (widget && widget->layout()) ? widget->layout()->contentsMargins().left() : 0;
            const SubControl first = (groupOption->subControls & SC_GroupBoxCheckBox) ? SC_GroupBoxCheckBox : SC_GroupBoxLabel;
            const QRect baseFirst = QProxyStyle::subControlRect(CC_GroupBox, groupOption, first, widget);
            return ((contents.left() + layoutMargin) - baseFirst.left());
        }

        QRect subControlRect(const ComplexControl control, const QStyleOptionComplex *option
                , const SubControl subControl, const QWidget *widget) const override
        {
            QRect rect = QProxyStyle::subControlRect(control, option, subControl, widget);
            if (control != CC_GroupBox)
                return rect;

            switch (subControl)
            {
            case SC_GroupBoxLabel:
                {
                    // Bold text is bigger than the space reserved for the regular one
                    const auto *groupOption = qstyleoption_cast<const QStyleOptionGroupBox *>(option);
                    if (groupOption)
                    {
                        QFont font = widget ? widget->font() : QApplication::font();
                        font.setWeight(QFont::DemiBold);
                        const QFontMetrics metrics {font};
                        rect.setWidth(metrics.horizontalAdvance(groupOption->text) + 4);
                        rect.setHeight(metrics.height() + 2);
                    }
                    rect.translate((groupOption ? titleShift(groupOption, widget) : 0), TITLE_TOP_INSET);
                }
                break;
            case SC_GroupBoxCheckBox:
                {
                    // Same line as the title
                    const QRect labelRect = subControlRect(control, option, SC_GroupBoxLabel, widget);
                    const auto *groupOption = qstyleoption_cast<const QStyleOptionGroupBox *>(option);
                    rect.translate((groupOption ? titleShift(groupOption, widget) : 0), 0);
                    rect.moveCenter(QPoint(rect.center().x(), labelRect.center().y()));
                }
                break;
            case SC_GroupBoxContents:
                // Gives the title room to breathe
                rect.adjust(CONTENTS_INSET, TITLE_TOP_INSET, -CONTENTS_INSET, -BOTTOM_GAP);
                break;
            default:
                break;
            }
            return rect;
        }
    };

    void styleItemView(QAbstractItemView *view)
    {
        static const char STYLED_PROPERTY[] = "qbt_modernStyled";
        if (view->property(STYLED_PROPERTY).toBool() || isInsideComboBox(view)
                || dynamic_cast<SidebarItemDelegate *>(view->itemDelegate()))
            return;
        view->setProperty(STYLED_PROPERTY, true);

        auto *style = new RoomyItemViewStyle(QApplication::style()->name());
        style->setParent(view);
        view->setStyle(style);

        // Child widgets take over the style of their parent, the header has its own
        if (auto *table = qobject_cast<QTableView *>(view))
            MacUtils::applyFlatHeaderStyle(table->horizontalHeader());
        else if (auto *tree = qobject_cast<QTreeView *>(view))
            MacUtils::applyFlatHeaderStyle(tree->header());
    }

    void styleGroupBox(QGroupBox *box)
    {
        static const char STYLED_PROPERTY[] = "qbt_boldTitleStyled";
        if (box->property(STYLED_PROPERTY).toBool())
            return;
        box->setProperty(STYLED_PROPERTY, true);

        auto *style = new BoldGroupTitleStyle(QApplication::style()->name());
        style->setParent(box);
        box->setStyle(style);
    }

    // Rounded, softly filled buttons that carry only an icon, like the folder pickers next to path fields
    class RoundedToolButtonStyle final : public QProxyStyle
    {
        static constexpr qreal RADIUS = 6;

    public:
        explicit RoundedToolButtonStyle(const QString &baseStyleKey)
            : QProxyStyle(baseStyleKey)
        {
        }

        void drawComplexControl(const ComplexControl control, const QStyleOptionComplex *option, QPainter *painter
                , const QWidget *widget) const override
        {
            const auto *toolOption = qstyleoption_cast<const QStyleOptionToolButton *>(option);
            if ((control != CC_ToolButton) || !toolOption || (toolOption->state & State_AutoRaise)
                    || (toolOption->features & (QStyleOptionToolButton::Menu | QStyleOptionToolButton::HasMenu)))
            {
                QProxyStyle::drawComplexControl(control, option, painter, widget);
                return;
            }

            const bool isEnabled = toolOption->state & State_Enabled;
            qreal alpha = 0.10;
            if (!isEnabled)
                alpha = 0.05;
            else if (toolOption->state & State_Sunken)
                alpha = 0.22;
            else if (toolOption->state & State_MouseOver)
                alpha = 0.16;

            QColor color = toolOption->palette.color(QPalette::ButtonText);
            color.setAlphaF(alpha);
            painter->save();
            painter->setRenderHint(QPainter::Antialiasing);
            painter->setPen(Qt::NoPen);
            painter->setBrush(color);
            painter->drawRoundedRect(QRectF(toolOption->rect).adjusted(0.5, 0.5, -0.5, -0.5), RADIUS, RADIUS);
            painter->restore();

            // The icon and text, without the panel of the base style
            QStyleOptionToolButton contentOption = *toolOption;
            contentOption.state &= ~(State_MouseOver | State_Sunken);
            proxy()->drawControl(CE_ToolButtonLabel, &contentOption, painter, widget);
        }
    };

    // Rounded text fields to go with the rounded buttons and pop-ups
    class RoundedFieldStyle final : public QProxyStyle
    {
        static constexpr qreal RADIUS = 6;

    public:
        explicit RoundedFieldStyle(const QString &baseStyleKey)
            : QProxyStyle(baseStyleKey)
        {
        }

        void drawPrimitive(const PrimitiveElement element, const QStyleOption *option, QPainter *painter
                , const QWidget *widget) const override
        {
            const auto *frameOption = qstyleoption_cast<const QStyleOptionFrame *>(option);
            if ((element == PE_PanelLineEdit) && frameOption && (frameOption->lineWidth > 0))
            {
                painter->save();
                painter->setRenderHint(QPainter::Antialiasing);
                const QRectF rect = QRectF(option->rect).adjusted(0.5, 0.5, -0.5, -0.5);
                painter->setBrush(option->palette.brush(QPalette::Base));
                painter->setPen(borderPen(option));
                painter->drawRoundedRect(rect, RADIUS, RADIUS);
                painter->restore();
                return;
            }
            if ((element == PE_FrameLineEdit) && frameOption && (frameOption->lineWidth > 0))
                return;

            QProxyStyle::drawPrimitive(element, option, painter, widget);
        }

        void drawComplexControl(const ComplexControl control, const QStyleOptionComplex *option, QPainter *painter
                , const QWidget *widget) const override
        {
            const auto *spinOption = qstyleoption_cast<const QStyleOptionSpinBox *>(option);
            if ((control != CC_SpinBox) || !spinOption || !spinOption->frame)
            {
                QProxyStyle::drawComplexControl(control, option, painter, widget);
                return;
            }

            const QRectF rect = QRectF(option->rect).adjusted(0.5, 0.5, -0.5, -0.5);
            QPainterPath path;
            path.addRoundedRect(rect, RADIUS, RADIUS);

            painter->save();
            painter->setRenderHint(QPainter::Antialiasing);
            painter->setClipPath(path);
            painter->fillRect(option->rect, option->palette.brush(QPalette::Base));
            QStyleOptionSpinBox buttonsOption = *spinOption;
            buttonsOption.frame = false;
            QProxyStyle::drawComplexControl(control, &buttonsOption, painter, widget);
            painter->setClipping(false);
            painter->setBrush(Qt::NoBrush);
            painter->setPen(borderPen(option));
            painter->drawRoundedRect(rect, RADIUS, RADIUS);
            painter->restore();
        }

    private:
        static QPen borderPen(const QStyleOption *option)
        {
            QColor color = option->palette.color(QPalette::Mid);
            color.setAlphaF(0.6);
            if (option->state & State_HasFocus)
                color = option->palette.color(QPalette::Highlight);
            return QPen(color, 1);
        }
    };

    // The text fields of the dark appearance are nearly black, much darker than the cards they sit on
    void lightenTextField(QWidget *field)
    {
        QPalette palette = field->palette();
        const QColor window = palette.color(QPalette::Window);
        if (window.lightnessF() > 0.5)
        {
            palette.setColor(QPalette::Base, QApplication::palette(field).color(QPalette::Base));
        }
        else
        {
            const QColor text = palette.color(QPalette::WindowText);
            QColor base = window;
            base.setRgbF(((window.redF() * 0.88) + (text.redF() * 0.12))
                    , ((window.greenF() * 0.88) + (text.greenF() * 0.12))
                    , ((window.blueF() * 0.88) + (text.blueF() * 0.12)));
            palette.setColor(QPalette::Base, base);
        }
        field->setPalette(palette);
    }

    // Keeps the field color in step when the appearance changes while the window exists
    class FieldPaletteWatcher final : public QObject
    {
    public:
        explicit FieldPaletteWatcher(QWidget *field)
            : QObject(field)
            , m_field {field}
        {
            field->installEventFilter(this);
        }

    private:
        bool eventFilter(QObject *watched, QEvent *event) override
        {
            if ((event->type() == QEvent::PaletteChange) && !m_isUpdating)
            {
                m_isUpdating = true;
                lightenTextField(m_field);
                m_isUpdating = false;
            }
            return QObject::eventFilter(watched, event);
        }

        QWidget *m_field = nullptr;
        bool m_isUpdating = false;
    };

    void adaptTextFieldColor(QWidget *field)
    {
        static const char WATCHED_PROPERTY[] = "qbt_fieldColorWatched";
        if (field->property(WATCHED_PROPERTY).toBool())
            return;
        field->setProperty(WATCHED_PROPERTY, true);

        lightenTextField(field);
        new FieldPaletteWatcher(field);
    }

    void styleTextField(QWidget *field)
    {
        static const char STYLED_PROPERTY[] = "qbt_roundedFieldStyled";
        if (field->property(STYLED_PROPERTY).toBool())
            return;
        field->setProperty(STYLED_PROPERTY, true);

        adaptTextFieldColor(field);

        // The text would otherwise touch the rounded border
        if (auto *edit = qobject_cast<QLineEdit *>(field))
            edit->setTextMargins(4, 0, 4, 0);
        else if (auto *innerEdit = field->findChild<QLineEdit *>())
            innerEdit->setTextMargins(6, 0, 0, 0);

        auto *style = new RoundedFieldStyle(QApplication::style()->name());
        style->setParent(field);
        field->setStyle(style);
        // The padding must not cut into the text of the compact number and time fields
        if (qobject_cast<QAbstractSpinBox *>(field))
            field->setMinimumWidth(field->sizeHint().width() + (qobject_cast<QDateTimeEdit *>(field) ? 16 : 10));
        field->updateGeometry();
    }

    // Menus and pop-up lists with a rounded highlight and roomier rows
    class ModernMenuStyle final : public QProxyStyle
    {
        static constexpr int SIDE_INSET = 6;
        static constexpr int TEXT_INSET = 10;
        static constexpr int CHECK_WIDTH = 18;
        static constexpr int ROW_PADDING = 6;
        static constexpr qreal HIGHLIGHT_RADIUS = 6;
        static constexpr int COMBO_LABEL_OFFSET = 1;

    public:
        explicit ModernMenuStyle(const QString &baseStyleKey)
            : QProxyStyle(baseStyleKey)
        {
        }

        QSize sizeFromContents(const ContentsType type, const QStyleOption *option, const QSize &contentsSize
                , const QWidget *widget) const override
        {
            QSize size = QProxyStyle::sizeFromContents(type, option, contentsSize, widget);
            const auto *item = qstyleoption_cast<const QStyleOptionMenuItem *>(option);
            if ((type == CT_MenuItem) && item && (item->menuItemType != QStyleOptionMenuItem::Separator))
            {
                size += QSize((2 * TEXT_INSET), ROW_PADDING);

                // The width the drawing below needs, the base style doesn't always count the text
                int needed = (2 * (SIDE_INSET + TEXT_INSET)) + item->fontMetrics.horizontalAdvance(item->text);
                if ((item->checkType != QStyleOptionMenuItem::NotCheckable) || item->menuHasCheckableItems)
                    needed += CHECK_WIDTH;
                if (!item->icon.isNull())
                    needed += (pixelMetric(PM_SmallIconSize, option, widget) + 8);
                if (item->menuItemType == QStyleOptionMenuItem::SubMenu)
                    needed += CHECK_WIDTH;
                size.setWidth(std::max(size.width(), needed));
            }
            return size;
        }

        QRect subControlRect(const ComplexControl control, const QStyleOptionComplex *option
                , const SubControl subControl, const QWidget *widget) const override
        {
            QRect rect = QProxyStyle::subControlRect(control, option, subControl, widget);
            const auto *combo = qobject_cast<const QComboBox *>(widget);
            if ((control == CC_ComboBox) && (subControl == SC_ComboBoxListBoxPopup) && combo)
            {
                // The pop-up is as wide as the combo box, the padding of the rows needs more
                const QFontMetrics metrics {combo->font()};
                int textWidth = 0;
                for (int i = 0; i < combo->count(); ++i)
                    textWidth = std::max(textWidth, metrics.horizontalAdvance(combo->itemText(i)));
                rect.setWidth(std::max(rect.width(), (textWidth + (2 * (SIDE_INSET + TEXT_INSET)) + CHECK_WIDTH)));
            }
            return rect;
        }

        void drawControl(const ControlElement element, const QStyleOption *option, QPainter *painter
                , const QWidget *widget) const override
        {
            if ((element == CE_ComboBoxLabel) && qobject_cast<const QComboBox *>(widget))
            {
                // The text sits a little above the middle of the drawn control
                QStyleOptionComboBox labelOption = *qstyleoption_cast<const QStyleOptionComboBox *>(option);
                labelOption.rect.translate(0, COMBO_LABEL_OFFSET);
                QProxyStyle::drawControl(element, &labelOption, painter, widget);
                return;
            }

            const auto *item = qstyleoption_cast<const QStyleOptionMenuItem *>(option);
            if ((element != CE_MenuItem) || !item
                    || (item->menuItemType == QStyleOptionMenuItem::Separator)
                    || (item->menuItemType == QStyleOptionMenuItem::EmptyArea))
            {
                QProxyStyle::drawControl(element, option, painter, widget);
                return;
            }

            const bool isEnabled = item->state & State_Enabled;
            const bool isSelected = isEnabled && (item->state & State_Selected);
            const QPalette::ColorGroup group = isEnabled ? QPalette::Active : QPalette::Disabled;
            const QColor textColor = item->palette.color(group, (isSelected ? QPalette::HighlightedText : QPalette::Text));
            const QRect row = item->rect.adjusted(SIDE_INSET, 1, -SIDE_INSET, -1);

            painter->save();
            painter->setRenderHint(QPainter::Antialiasing);
            if (isSelected)
            {
                painter->setPen(Qt::NoPen);
                painter->setBrush(item->palette.color(QPalette::Highlight));
                painter->drawRoundedRect(row, HIGHLIGHT_RADIUS, HIGHLIGHT_RADIUS);
            }

            painter->setFont(item->font);
            painter->setPen(textColor);

            int x = row.left() + TEXT_INSET;
            if ((item->checkType != QStyleOptionMenuItem::NotCheckable) || item->menuHasCheckableItems)
            {
                if (item->checked)
                    painter->drawText(QRect(x, row.top(), CHECK_WIDTH, row.height()), Qt::AlignCenter, QStringLiteral("\u2713"));
                x += CHECK_WIDTH;
            }

            if (!item->icon.isNull())
            {
                const int iconSize = pixelMetric(PM_SmallIconSize, option, widget);
                const QIcon::Mode mode = !isEnabled ? QIcon::Disabled : (isSelected ? QIcon::Active : QIcon::Normal);
                item->icon.paint(painter, QRect(x, (row.top() + ((row.height() - iconSize) / 2)), iconSize, iconSize)
                        , Qt::AlignCenter, mode, (item->checked ? QIcon::On : QIcon::Off));
                x += (iconSize + 8);
            }

            const QRect textRect {x, row.top(), (row.right() - x - TEXT_INSET), row.height()};
            const int tabIndex = item->text.indexOf(u'\t');
            const QString label = (tabIndex >= 0) ? item->text.left(tabIndex) : item->text;
            painter->drawText(textRect, (Qt::AlignLeft | Qt::AlignVCenter | Qt::TextHideMnemonic), label);

            if (item->menuItemType == QStyleOptionMenuItem::SubMenu)
            {
                painter->drawText(textRect, (Qt::AlignRight | Qt::AlignVCenter), QStringLiteral("\u203A"));
            }
            else if (tabIndex >= 0)
            {
                painter->drawText(textRect, (Qt::AlignRight | Qt::AlignVCenter), item->text.mid(tabIndex + 1));
            }
            painter->restore();
        }
    };

    void styleMenu(QWidget *menu)
    {
        static const char STYLED_PROPERTY[] = "qbt_modernMenuStyled";
        if (menu->property(STYLED_PROPERTY).toBool())
            return;
        menu->setProperty(STYLED_PROPERTY, true);

        auto *style = new ModernMenuStyle(QApplication::style()->name());
        style->setParent(menu);
        menu->setStyle(style);
    }

    void styleToolButton(QToolButton *button)
    {
        static const char STYLED_PROPERTY[] = "qbt_roundedToolButtonStyled";
        if (button->property(STYLED_PROPERTY).toBool() || button->autoRaise())
            return;
        button->setProperty(STYLED_PROPERTY, true);

        auto *style = new RoundedToolButtonStyle(QApplication::style()->name());
        style->setParent(button);
        button->setStyle(style);
    }

    class DialogStyler final : public QObject
    {
    public:
        using QObject::QObject;

    private:
        bool eventFilter(QObject *watched, QEvent *event) override
        {
            if (event->type() == QEvent::Polish)
            {
                if (qobject_cast<QMenu *>(watched) || qobject_cast<QComboBox *>(watched))
                    styleMenu(static_cast<QWidget *>(watched));

                if (auto *dialog = qobject_cast<QDialog *>(watched))
                {
                    for (QAbstractItemView *view : dialog->findChildren<QAbstractItemView *>())
                    {
                        if (!qobject_cast<QHeaderView *>(view))
                            styleItemView(view);
                    }

                    for (QGroupBox *box : dialog->findChildren<QGroupBox *>())
                        styleGroupBox(box);

                    for (QLineEdit *edit : dialog->findChildren<QLineEdit *>())
                    {
                        if (!isInsideComboBox(edit))
                            styleTextField(edit);
                    }
                    for (QAbstractSpinBox *spinBox : dialog->findChildren<QAbstractSpinBox *>())
                        styleTextField(spinBox);
                    for (QToolButton *button : dialog->findChildren<QToolButton *>())
                        styleToolButton(button);
                    for (QTextEdit *edit : dialog->findChildren<QTextEdit *>())
                        adaptTextFieldColor(edit);
                    for (QPlainTextEdit *edit : dialog->findChildren<QPlainTextEdit *>())
                        adaptTextFieldColor(edit);
                }
            }
            return QObject::eventFilter(watched, event);
        }
    };
}

namespace
{
    // The style marks widgets to be laid out by their visible rectangle while it polishes them, which happens as the
    // dialog is shown. The mark is replaced once that is done
    class FullLayoutRectApplier final : public QObject
    {
    public:
        using QObject::QObject;

    private:
        bool eventFilter(QObject *watched, QEvent *event) override
        {
            if (event->type() == QEvent::Show)
            {
                auto *dialog = static_cast<QWidget *>(watched);
                QMetaObject::invokeMethod(dialog, [dialog]
                {
                    const auto widgets = dialog->findChildren<QWidget *>();
                    for (QWidget *widget : widgets)
                    {
                        if (qobject_cast<QAbstractButton *>(widget) || qobject_cast<QComboBox *>(widget) || qobject_cast<QGroupBox *>(widget)
                                || qobject_cast<QAbstractSpinBox *>(widget) || qobject_cast<QLineEdit *>(widget))
                        {
                            widget->ensurePolished();
                            widget->setAttribute(Qt::WA_LayoutUsesWidgetRect, true);
                            widget->updateGeometry();
                        }
                    }
                }, Qt::QueuedConnection);
            }
            return QObject::eventFilter(watched, event);
        }
    };
}

namespace
{
    class DimmedLabelWatcher final : public QObject
    {
    public:
        explicit DimmedLabelWatcher(QLabel *label)
            : QObject(label)
            , m_label {label}
        {
            label->installEventFilter(this);
            update();
        }

    private:
        bool eventFilter(QObject *watched, QEvent *event) override
        {
            if ((event->type() == QEvent::PaletteChange) && !m_isUpdating)
                update();
            return QObject::eventFilter(watched, event);
        }

        void update()
        {
            m_isUpdating = true;
            // Blend from the application's own colors, because the label's palette holds the dimmed one
            const QPalette base = QApplication::palette(m_label);
            const QColor text = base.color(QPalette::WindowText);
            const QColor background = base.color(QPalette::Window);
            constexpr qreal TEXT_SHARE = 0.62;

            QPalette palette = m_label->palette();
            palette.setColor(QPalette::WindowText, QColor::fromRgbF(
                    ((text.redF() * TEXT_SHARE) + (background.redF() * (1 - TEXT_SHARE)))
                    , ((text.greenF() * TEXT_SHARE) + (background.greenF() * (1 - TEXT_SHARE)))
                    , ((text.blueF() * TEXT_SHARE) + (background.blueF() * (1 - TEXT_SHARE)))));
            m_label->setPalette(palette);
            m_isUpdating = false;
        }

        QLabel *m_label = nullptr;
        bool m_isUpdating = false;
    };
}

namespace
{
    class FlatHeaderStyle final : public QProxyStyle
    {
        static constexpr int HORIZONTAL_PADDING = 8;
        static constexpr int VERTICAL_PADDING = 5;

    public:
        // The proxy owns the style created from this key, so it can't share the application's instance
        explicit FlatHeaderStyle(const QString &baseStyleKey)
            : QProxyStyle(baseStyleKey)
        {
        }

        QSize sizeFromContents(const ContentsType type, const QStyleOption *option, const QSize &contentsSize
                , const QWidget *widget) const override
        {
            QSize size = QProxyStyle::sizeFromContents(type, option, contentsSize, widget);
            if (type == CT_HeaderSection)
                size += QSize((2 * HORIZONTAL_PADDING), (2 * VERTICAL_PADDING));
            return size;
        }

        void drawControl(const ControlElement element, const QStyleOption *option, QPainter *painter
                , const QWidget *widget) const override
        {
            if (element == CE_HeaderLabel)
            {
                // Same label, moved inside the padding
                QStyleOptionHeader labelOption = *qstyleoption_cast<const QStyleOptionHeader *>(option);
                labelOption.rect.adjust(HORIZONTAL_PADDING, 0, -HORIZONTAL_PADDING, 0);
                QProxyStyle::drawControl(element, &labelOption, painter, widget);
                return;
            }

            if (element != CE_HeaderSection)
            {
                QProxyStyle::drawControl(element, option, painter, widget);
                return;
            }

            painter->save();
            painter->fillRect(option->rect, option->palette.brush(QPalette::Base));
            QColor line = option->palette.color(QPalette::Mid);
            line.setAlphaF(0.6);
            painter->fillRect(QRect(option->rect.left(), option->rect.bottom(), option->rect.width(), 1), line);

            // A short, soft divider between the columns
            const auto *headerOption = qstyleoption_cast<const QStyleOptionHeader *>(option);
            if (headerOption && (headerOption->position != QStyleOptionHeader::End)
                    && (headerOption->position != QStyleOptionHeader::OnlyOneSection))
            {
                QColor divider = option->palette.color(QPalette::WindowText);
                divider.setAlphaF(0.22);
                const int inset = option->rect.height() / 4;
                const QRect dividerRect {(option->rect.right() - 1), (option->rect.top() + inset), 1
                        , (option->rect.height() - (2 * inset))};
                painter->fillRect(dividerRect, divider);
            }
            painter->restore();
        }
    };
}

namespace
{
    class CenteredMenuIndicatorStyle final : public QProxyStyle
    {
    public:
        explicit CenteredMenuIndicatorStyle(const QString &baseStyleKey)
            : QProxyStyle(baseStyleKey)
        {
        }

        void drawPrimitive(const PrimitiveElement element, const QStyleOption *option, QPainter *painter
                , const QWidget *widget) const override
        {
            if ((element == PE_IndicatorArrowDown) && qobject_cast<const QToolButton *>(widget))
            {
                QStyleOption arrowOption = *option;
                arrowOption.rect.moveTop((widget->height() - arrowOption.rect.height()) / 2);
                QProxyStyle::drawPrimitive(element, &arrowOption, painter, widget);
                return;
            }

            QProxyStyle::drawPrimitive(element, option, painter, widget);
        }
    };
}

namespace
{
    class SoftSeparator final : public QWidget
    {
    public:
        SoftSeparator(QWidget *parent, const int width, const int lineHeight)
            : QWidget(parent)
            , m_width {width}
            , m_lineHeight {lineHeight}
        {
            setSizePolicy(QSizePolicy::Fixed, QSizePolicy::Preferred);
        }

        QSize sizeHint() const override
        {
            return {m_width, m_lineHeight};
        }

    private:
        void paintEvent(QPaintEvent *) override
        {
            // Taken from the palette at paint time, so it follows the appearance
            QColor color = palette().color(QPalette::WindowText);
            color.setAlphaF(0.22);

            QPainter painter {this};
            painter.fillRect(QRect((width() / 2), ((height() - m_lineHeight) / 2), 1, m_lineHeight), color);
        }

        int m_width = 0;
        int m_lineHeight = 0;
    };
}

namespace MacUtils
{
    QWidget *makeSoftSeparator(QWidget *parent, const int width, const int lineHeight)
    {
        return new SoftSeparator(parent, width, lineHeight);
    }

    void dimLabel(QLabel *label)
    {
        static const char DIMMED_PROPERTY[] = "qbt_dimmedLabel";
        if (label->property(DIMMED_PROPERTY).toBool())
            return;
        label->setProperty(DIMMED_PROPERTY, true);
        new DimmedLabelWatcher(label);
    }

    void styleCardGroupBox(QGroupBox *box)
    {
        styleGroupBox(box);
    }

    void useFullLayoutRects(QWidget *dialog)
    {
        dialog->installEventFilter(new FullLayoutRectApplier(dialog));
    }

    void installDialogStyling()
    {
        static bool isInstalled = false;
        if (isInstalled)
            return;
        isInstalled = true;

        qApp->installEventFilter(new DialogStyler(qApp));
    }

    QWidget *makeRoundedCard(QWidget *content, const qreal radius, const QMargins &margins)
    {
        auto *card = new QWidget;
        auto *layout = new QGridLayout(card);
        layout->setContentsMargins(margins);
        layout->addWidget(content, 0, 0);
        // Added to the same cell after the content, so it is stacked on top of it
        layout->addWidget(new RoundedCornerCutout(card, radius), 0, 0);
        return card;
    }

    void applySidebarListStyle(QAbstractItemView *view)
    {
        if (dynamic_cast<SidebarItemDelegate *>(view->itemDelegate()))
            return;

        view->setItemDelegate(new SidebarItemDelegate(view));
        // The height of some lists is derived from the item size
        view->updateGeometry();
    }

    void centerMenuIndicator(QToolButton *button)
    {
        auto *style = new CenteredMenuIndicatorStyle(QApplication::style()->name());
        style->setParent(button);
        button->setStyle(style);
    }

    void applyFlatHeaderStyle(QHeaderView *header)
    {
        auto *style = new FlatHeaderStyle(QApplication::style()->name());
        style->setParent(header);
        header->setStyle(style);
    }

    QPixmap pixmapForExtension(const QString &ext, const QSize &size)
    {
        @autoreleasepool
        {
            const NSImage *image = [[NSWorkspace sharedWorkspace]
                iconForContentType:[UTType typeWithFilenameExtension:ext.toNSString()]];
            if (image)
            {
                NSRect rect = NSMakeRect(0, 0, size.width(), size.height());
                CGImageRef cgImage = [image CGImageForProposedRect:&rect context:nil hints:nil];
                return QPixmap::fromImage(qt_mac_toQImage(cgImage));
            }

            return QPixmap();
        }
    }

    void overrideDockClickHandler(bool (*dockClickHandler)(id, SEL, ...))
    {
        NSApplication *appInst = [NSApplication sharedApplication];

        if (!appInst)
            return;

        Class delClass = [[appInst delegate] class];
        SEL shouldHandle = sel_registerName("applicationShouldHandleReopen:hasVisibleWindows:");

        if (class_getInstanceMethod(delClass, shouldHandle))
        {
            if (class_replaceMethod(delClass, shouldHandle, reinterpret_cast<IMP>(dockClickHandler), "B@:"))
                qDebug("Registered dock click handler (replaced original method)");
            else
                qWarning("Failed to replace method for dock click handler");
        }
        else
        {
            if (class_addMethod(delClass, shouldHandle, reinterpret_cast<IMP>(dockClickHandler), "B@:"))
                qDebug("Registered dock click handler");
            else
                qWarning("Failed to register dock click handler");
        }
    }

    void askForNotificationPermission()
    {
        @autoreleasepool
        {
            [UNUserNotificationCenter.currentNotificationCenter requestAuthorizationWithOptions:
                    (UNAuthorizationOptionAlert + UNAuthorizationOptionSound)
                            completionHandler:^([[maybe_unused]] BOOL granted, NSError * _Nullable error)
                            {
                                if (error)
                                {
                                    LogMsg(QCoreApplication::translate("MacUtils", "Permission for notifications not granted. Error: \"%1\"").arg
                                                                               (QString::fromNSString(error.localizedDescription)), Log::WARNING);
                                }
                            }];
        }
    }

    void displayNotification(const QString &title, const QString &message)
    {
        @autoreleasepool
        {
            UNMutableNotificationContent *content = [[UNMutableNotificationContent alloc] init];
            content.title = title.toNSString();
            content.body = message.toNSString();
            content.sound = [UNNotificationSound defaultSound];
            UNNotificationRequest *request = [UNNotificationRequest requestWithIdentifier:
                                              [[NSUUID UUID] UUIDString] content:content
                                                                                trigger:nil];
            [UNUserNotificationCenter.currentNotificationCenter
                addNotificationRequest:request withCompletionHandler:nil];
        }
    }

    void openFiles(const PathList &pathList)
    {
        @autoreleasepool
        {
            NSMutableArray *pathURLs = [NSMutableArray arrayWithCapacity:pathList.size()];

            for (const auto &path : pathList)
                [pathURLs addObject:[NSURL fileURLWithPath:path.toString().toNSString()]];

            // In some unknown way, the next line affects Qt's main loop causing the crash
            // in QApplication::exec() on processing next event after this call.
            // Even crash doesn't happen exactly after this call, it will happen on
            // application exit. Call stack and disassembly are the same in all cases.
            // But running it in another thread (aka in background) solves the issue.
            dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^
            {
                [[NSWorkspace sharedWorkspace] activateFileViewerSelectingURLs:pathURLs];
            });
        }
    }

    bool isMagnetLinkAssocSet()
    {
        @autoreleasepool
        {
            const NSURL *magnetStandardURL = [[NSWorkspace sharedWorkspace] URLForApplicationToOpenURL:[NSURL URLWithString:@"magnet:"]];
            const NSURL *qbtURL = [[NSBundle mainBundle] bundleURL];
            return [magnetStandardURL isEqual:qbtURL];
        }
    }

    void setMagnetLinkAssoc()
    {
        @autoreleasepool
        {
            [[NSWorkspace sharedWorkspace] setDefaultApplicationAtURL:[[NSBundle mainBundle] bundleURL]
                toOpenURLsWithScheme:@"magnet" completionHandler:nil];
        }
    }

    bool isTorrentFileAssocSet()
    {
        @autoreleasepool
        {
            const NSURL *torrentStandardURL = [[NSWorkspace sharedWorkspace]
                URLForApplicationToOpenContentType:[UTType typeWithFilenameExtension:@"torrent"]];
            const NSURL *qbtURL = [[NSBundle mainBundle] bundleURL];
            return [torrentStandardURL isEqual:qbtURL];
        }
    }

    void setTorrentFileAssoc()
    {
        @autoreleasepool
        {
            [[NSWorkspace sharedWorkspace] setDefaultApplicationAtURL:[[NSBundle mainBundle] bundleURL]
                toOpenContentType:[UTType typeWithFilenameExtension:@"torrent"]
                completionHandler:nil];
        }
    }

    QString badgeLabelText()
    {
        return QString::fromNSString(NSApp.dockTile.badgeLabel);
    }

    void setBadgeLabelText(const QString &text)
    {
        NSApp.dockTile.badgeLabel = text.toNSString();
    }

    void setupWindowMenu(QMenu *windowMenu)
    {
        Q_ASSERT(windowMenu);
        if (!windowMenu) [[unlikely]]
            return;

        @autoreleasepool
        {
            NSMenu *nsWindowMenu = windowMenu->toNSMenu();

            if (!nsWindowMenu)
            {
                qWarning("Failed to get NSMenu from QMenu for Window menu setup");
                return;
            }

            [nsWindowMenu setTitle:NSLocalizedStringFromTableInBundle(
                              @"Window",
                              @"MenuCommands",
                              [NSBundle bundleForClass:[NSApplication class]],
                              @"")];

            NSMenuItem *minimizeItem = [[[NSMenuItem alloc]
                initWithTitle:NSLocalizedStringFromTableInBundle(
                    @"Minimize",
                    @"MenuCommands",
                    [NSBundle bundleForClass:[NSApplication class]],
                    @"")
                action:@selector(performMiniaturize:)
                keyEquivalent:@"m"] autorelease];
            [nsWindowMenu addItem:minimizeItem];

            NSMenuItem *zoomItem = [[[NSMenuItem alloc]
                initWithTitle:NSLocalizedStringFromTableInBundle(
                    @"Zoom",
                    @"MenuCommands",
                    [NSBundle bundleForClass:[NSApplication class]],
                    @"")
                action:@selector(performZoom:)
                keyEquivalent:@""] autorelease];
            [nsWindowMenu addItem:zoomItem];

            NSMenuItem *fullScreenItem = [[[NSMenuItem alloc]
                initWithTitle:NSLocalizedStringFromTableInBundle(
                    @"Enter Full Screen",
                    @"MenuCommands",
                    [NSBundle bundleForClass:[NSApplication class]],
                    @"")
                action:@selector(toggleFullScreen:)
                keyEquivalent:@"f"] autorelease];
            fullScreenItem.keyEquivalentModifierMask = (NSEventModifierFlagControl | NSEventModifierFlagCommand);
            [nsWindowMenu addItem:fullScreenItem];

            [nsWindowMenu addItem:[NSMenuItem separatorItem]];

            NSMenuItem *bringAllToFrontItem = [[[NSMenuItem alloc]
                initWithTitle:NSLocalizedStringFromTableInBundle(
                    @"Bring All to Front",
                    @"MenuCommands",
                    [NSBundle bundleForClass:[NSApplication class]],
                    @"")
                action:@selector(arrangeInFront:)
                keyEquivalent:@""] autorelease];
            [nsWindowMenu addItem:bringAllToFrontItem];

            // Set it as the Window menu for the application
            // macOS will automatically populate it with the remaining standard window operations
            [NSApp setWindowsMenu:nsWindowMenu];
        }
    }

    void enableTranslucentBackdrop(QWidget *window)
    {
        @autoreleasepool
        {
            NSView *contentView = reinterpret_cast<NSView *>(window->winId());
            NSWindow *nsWindow = contentView.window;
            NSView *frameView = contentView.superview;
            if (!nsWindow || !frameView)
                return;

            static NSString *const backdropId = @"org.qbittorrent.backdrop";
            for (NSView *subview in frameView.subviews)
            {
                if ([subview.identifier isEqualToString:backdropId])
                    return;
            }

            nsWindow.opaque = NO;
            nsWindow.backgroundColor = NSColor.clearColor;
            nsWindow.titlebarAppearsTransparent = YES;

            NSVisualEffectView *backdrop = [[[NSVisualEffectView alloc] initWithFrame:frameView.bounds] autorelease];
            backdrop.identifier = backdropId;
            backdrop.material = NSVisualEffectMaterialSidebar;
            backdrop.blendingMode = NSVisualEffectBlendingModeBehindWindow;
            backdrop.state = NSVisualEffectStateActive;
            backdrop.autoresizingMask = (NSViewWidthSizable | NSViewHeightSizable);
            [frameView addSubview:backdrop positioned:NSWindowBelow relativeTo:nil];
        }
    }
}
