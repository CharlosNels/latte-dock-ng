/*
    SPDX-FileCopyrightText: 2020 Michail Vourlakos <mvourlakos@gmail.com>
    SPDX-License-Identifier: GPL-2.0-or-later
*/

import QtQuick

import org.kde.latte.core as LatteCore

import "./privates" as Ability

Ability.ParabolicEffectPrivate {
    //! The dock now lengthens with the wave (item slots grow, see
    //! ParabolicItem.fixedSlot), and the containment background follows the row,
    //! so the parabolic end spacers must stay inert: stretching them on top of
    //! the growing slots would add the growth twice.
    readonly property bool slotsKeepSize: true

    isEnabled: factor.zoom>1 && !root.editMode
    factor.zoom: {
        var storedZoom = LatteCore.WindowSystem.compositingActive && animations.active ? ( 1 + (plasmoid.configuration.zoomLevel / 20) ) : 1;
        var maxSize = storedZoom * metrics.iconSize;
        //! round to nearest odd number
        maxSize = 2 * Math.round(Math.round(maxSize) / 2);

        //! this way we make sure that the iconSize at the maximum of its parabolic effect is an integer
        return (maxSize/metrics.iconSize);
    }
    factor.maxZoom: Math.max(factor.zoom, animations.requirements.zoomFactor)
    factor.marginThicknessZoomInPercentage: settings ? settings.thicknessMarginInfluence : 1.0 //100%
    restoreZoomIsBlocked: restoreZoomIsBlockedFromApplet || layouts.contextMenuIsShown
    spread: settings ? settings.parabolicSpread : 3

    //! Content length the containment has to hold while the wave runs, or -1
    //! when it should simply follow its contents. The background keeps the
    //! capsule at this length so the magnified row grows inside a fixed frame
    //! instead of dragging both dock edges along on every spring frame.
    readonly property real stretchedLength: (stretchProgress > 0.0005 && restingLength > 0)
                                            ? restingLength + reserveLength * stretchProgress : -1

    currentParabolicItem: view ? view.parabolic.currentItem : null
}
