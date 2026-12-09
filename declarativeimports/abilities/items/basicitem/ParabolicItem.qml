/*
    SPDX-FileCopyrightText: 2016 Smith AR <audoban@openmailbox.org>
    SPDX-FileCopyrightText: 2016 Michail Vourlakos <mvourlakos@gmail.com>
    SPDX-License-Identifier: GPL-2.0-or-later
*/

import QtQuick
import QtQuick.Effects

import org.kde.plasma.core as PlasmaCore

import org.kde.latte.core as LatteCore

Item{
    id: parabolicItem
    //! No pixel rounding on the slot: while the wave runs the slot grows
    //! sub-pixel, and rounding it to whole pixels makes every icon jump 1 px at a
    //! time as the row re-centres around it. At rest `length` already equals the
    //! integral resting slot, so the resting geometry is unchanged.
    width: abilityItem.isHorizontal ? length : thickness
    height: abilityItem.isHorizontal ? thickness : length

    //! Immersive magnification: the layout slot grows with the icon, so the
    //! neighbours are pushed aside and the dock lengthens exactly like the
    //! macOS/win-vivid-bar fisheye (their LayoutEngine::CalculateXPositions
    //! recomputes icon positions from the scaled widths). The wave itself is
    //! sampled in *resting* slot coordinates (see ParabolicEventsArea), so a
    //! growing slot can no longer drag its own peak: that feedback loop was why
    //! slots used to be frozen, and freezing them made magnified icons overlap
    //! instead of pushing their neighbours away.
    readonly property bool fixedSlot: false
    readonly property real slotLength: abilityItem.abilities.metrics.totals.length
    readonly property real slotThickness: abilityItem.abilities.metrics.totals.thickness
                                          + abilityItem.abilities.metrics.margin.screenEdge

    readonly property real length: (!abilityItem.visible || abilityItem.isSeparator) ? 0
                                                                                    : (fixedSlot ? slotLength : basicScalingLength)

    readonly property real thickness: (!abilityItem.visible ? 0 : (abilityItem.isSeparator ?
                                                                       abilityItem.abilities.metrics.mask.thickness.normalForItems :
                                                                       (fixedSlot ? slotThickness
                                                                                  : basicScalingThickness + abilityItem.abilities.metrics.margin.screenEdge)))

    property bool isParabolicEventBlocked: false
    property bool isUpdatingOnlySpacers: false
    property bool isZoomed: false

    //scales which are used mainly for activating InLauncher
    ////Scalers///////
    property bool hasZoomPerAxis: ((zoomLength !== 1.0) || (zoomThickness !== 1.0) )

    property real zoom: 1.0
    property real zoomLength: 1.0
    property real zoomThickness: 1.0

    //! Spring-driven magnification. The parabolic wave writes zoomTarget; the
    //! driver below integrates zoom towards it with the shared symplectic
    //! spring (abilities.parabolic.integrateSpring, the same model win-vivid-bar
    //! uses for its icon scale) and stops as soon as the spring has settled.
    //! Retargeting mid-flight keeps the current velocity instead of restarting
    //! a fixed-duration easing curve, which is what made fast pointer movement
    //! look stepped.
    property real zoomTarget: 1.0
    property var zoomSpring: ({ value: 1.0, velocity: 0.0 })
    //! Mirror of zoomSpring.velocity: reading it off the JS object would not
    //! notify the driver's running binding.
    property real zoomVelocity: 0.0

    //! True while the spring rests exactly on its target. Callers that used to
    //! test `zoom === factor.zoom` to mean "not animating" must use this
    //! instead: with the cosine falloff an item only reaches factor.zoom at the
    //! pointer's center, and the value is mid-flight most of the time.
    readonly property bool zoomSettled: zoomVelocity === 0 && zoom === zoomTarget

    property real scaleLength: hasZoomPerAxis ? zoomLength : zoom
    property real scaleThickness: hasZoomPerAxis ? zoomThickness : zoom

    readonly property real marginZoom: 1 + ((zoom-1) * abilityItem.abilities.parabolic.factor.marginThicknessZoomInPercentage)
    readonly property real marginScaleThickness: 1 + ((scaleThickness-1) * abilityItem.abilities.parabolic.factor.marginThicknessZoomInPercentage)

    property real cleanScalingLength: abilityItem.abilities.metrics.totals.length * zoom
    property real cleanScalingThickness: (abilityItem.abilities.metrics.iconSize * zoom) + (abilityItem.abilities.metrics.totals.thicknessEdges * marginZoom)

    property real basicScalingLength: hasZoomPerAxis ? abilityItem.abilities.metrics.totals.length * scaleLength : cleanScalingLength
    property real basicScalingThickness: hasZoomPerAxis ? (abilityItem.abilities.metrics.iconSize * scaleThickness) + (abilityItem.abilities.metrics.totals.thicknessEdges * marginScaleThickness) :
                                                          cleanScalingThickness

    property real regulatorLength: abilityItem.isSeparator ? (abilityItem.isHorizontal ? width : height) : basicScalingLength
    property real regulatorThickness: abilityItem.isSeparator ? (abilityItem.isHorizontal ? height : width) : basicScalingThickness

    property real visualScaledLength: (abilityItem.abilities.metrics.iconSize + abilityItem.abilities.metrics.totals.lengthPaddings) * zoom
    property real visualScaledThickness: cleanScalingThickness
    /// end of Scalers///////  

    readonly property alias contentItemContainer: _contentItemContainer
    readonly property alias titleTooltipVisualParent: _titleTooltipVisualParent

    readonly property string bothAxisZoomEvent: parabolicItem + "_zoom"

    //! Frame-synced spring driver. Runs only while the value is off target or
    //! still moving, so a dock at rest costs nothing.
    //! Use frameTime, not smoothFrameTime: the smoothed variant is an EMA that
    //! restarts at ~10% of the real frame duration every time the driver starts,
    //! so the first ~20 frames of every gesture would integrate 2-10x too little
    //! time and the zoom would visibly lag behind the pointer.
    FrameAnimation {
        id: zoomSpringDriver
        running: parabolicItem.zoom !== parabolicItem.zoomTarget
                 || parabolicItem.zoomVelocity !== 0
        onTriggered: parabolicItem.stepZoom(zoomSpringDriver.frameTime)
    }

    function stepZoom(dt) {
        var spring = parabolicItem.zoomSpring;

        if (abilityItem.abilities.parabolic.integrateSpring(spring, dt, parabolicItem.zoomTarget)) {
            parabolicItem.zoomVelocity = 0;
            parabolicItem.zoom = parabolicItem.zoomTarget;
        } else {
            parabolicItem.zoomVelocity = spring.velocity;
            parabolicItem.zoom = spring.value;
        }
    }

    //! Jump straight to a zoom value, bypassing the spring. Used by state
    //! resets that must not animate (form factor changes, task handoffs).
    function snapZoom(value) {
        parabolicItem.zoomSpring.value = value;
        parabolicItem.zoomSpring.velocity = 0;
        parabolicItem.zoomTarget = value;
        parabolicItem.zoomVelocity = 0;
        parabolicItem.zoom = value;
    }

    Item{
        anchors.bottom: (abilityItem.location === PlasmaCore.Types.BottomEdge) ? parent.bottom : undefined
        anchors.top: (abilityItem.location === PlasmaCore.Types.TopEdge) ? parent.top : undefined
        anchors.left: (abilityItem.location === PlasmaCore.Types.LeftEdge) ? parent.left : undefined
        anchors.right: (abilityItem.location === PlasmaCore.Types.RightEdge) ? parent.right : undefined

        anchors.horizontalCenter: abilityItem.isHorizontal ? parent.horizontalCenter : undefined
        anchors.verticalCenter: abilityItem.isHorizontal ? undefined : parent.verticalCenter

        anchors.bottomMargin: (abilityItem.location === PlasmaCore.Types.BottomEdge) ? abilityItem.abilities.metrics.margin.screenEdge : 0
        anchors.topMargin: (abilityItem.location === PlasmaCore.Types.TopEdge) ? abilityItem.abilities.metrics.margin.screenEdge : 0
        anchors.leftMargin: (abilityItem.location === PlasmaCore.Types.LeftEdge) ? abilityItem.abilities.metrics.margin.screenEdge : 0
        anchors.rightMargin: (abilityItem.location === PlasmaCore.Types.RightEdge) ? abilityItem.abilities.metrics.margin.screenEdge : 0

        width: Math.round(abilityItem.isHorizontal ? parabolicItem.regulatorLength : parabolicItem.regulatorThickness)
        height: Math.round(abilityItem.isHorizontal ? parabolicItem.regulatorThickness : parabolicItem.regulatorLength)

        TitleTooltipParent{
            id: _titleTooltipVisualParent
            thickness: abilityItem.abilities.metrics.mask.thickness.zoomedForItems - abilityItem.abilities.metrics.margin.screenEdge
        }

        //fix bug #478, when changing form factor sometimes the tasks are not positioned
        //correctly, in such case we make a fast reinitialization for the sizes
        Connections {
            target: plasmoid
            function onFormFactorChanged() {
                parabolicItem.snapZoom(1.01);
                parabolicItem.zoomLength = 1.01;
                parabolicItem.zoomThickness = 1.01;

                parabolicItem.snapZoom(1);
                parabolicItem.zoomLength = 1;
                parabolicItem.zoomThickness = 1;
            }
        }

        //! Shadows
        Loader{
            anchors.fill: _contentItemContainer
            active: abilityItem.abilities.myView.itemShadow.isEnabled
                    && !abilityItem.isSeparator
                    && abilityItem.abilities.environment.isGraphicsSystemAccelerated

            sourceComponent: MultiEffect{
                anchors.fill: parent
                transformOrigin: abilityItem.iconTransformOrigin
                opacity: abilityItem.iconOpacity
                rotation: abilityItem.iconRotation
                scale: abilityItem.iconScale
                shadowEnabled: true
                shadowColor: abilityItem.abilities.myView.itemShadow.shadowColor
                source: _contentItemContainer
                shadowBlur: 0.5
                shadowVerticalOffset: 2
            }
        }

        //! Main contented item
        Item {
            id: _contentItemContainer
            anchors.bottom: (abilityItem.location === PlasmaCore.Types.BottomEdge) ? parent.bottom : undefined
            anchors.top: (abilityItem.location === PlasmaCore.Types.TopEdge) ? parent.top : undefined
            anchors.left: (abilityItem.location === PlasmaCore.Types.LeftEdge) ? parent.left : undefined
            anchors.right: (abilityItem.location === PlasmaCore.Types.RightEdge) ? parent.right : undefined

            anchors.horizontalCenter: abilityItem.isHorizontal ? parent.horizontalCenter : undefined
            anchors.verticalCenter: abilityItem.isHorizontal ? undefined : parent.verticalCenter

            anchors.bottomMargin: (abilityItem.location === PlasmaCore.Types.BottomEdge) ? tailMargin + abilityItem.iconOffsetY : 0
            anchors.topMargin: (abilityItem.location === PlasmaCore.Types.TopEdge) ? tailMargin + abilityItem.iconOffsetY : 0
            anchors.leftMargin: (abilityItem.location === PlasmaCore.Types.LeftEdge) ? tailMargin + abilityItem.iconOffsetX : 0
            anchors.rightMargin: (abilityItem.location === PlasmaCore.Types.RightEdge) ? tailMargin + abilityItem.iconOffsetX : 0

            anchors.horizontalCenterOffset: abilityItem.isHorizontal ? abilityItem.iconOffsetX : 0
            anchors.verticalCenterOffset: abilityItem.isVertical ? abilityItem.iconOffsetY : 0

            transformOrigin: abilityItem.iconTransformOrigin
            opacity: abilityItem.iconOpacity
            rotation: abilityItem.iconRotation
            scale: abilityItem.iconScale

            width: newTempSize
            height: width
            visible: !abilityItem.isSeparator

            property int zoomedSize: abilityItem.abilities.parabolic.factor.zoom * abilityItem.abilities.metrics.iconSize
            property real basicScalingLength: abilityItem.abilities.metrics.iconSize * (parabolicItem.hasZoomPerAxis ? parabolicItem.scaleLength : parabolicItem.zoom)
            property real basicScalingThickness: proposedItemThickness * appliedZoom

            readonly property real appliedZoom: (parabolicItem.hasZoomPerAxis ? parabolicItem.scaleThickness : parabolicItem.zoom)
            readonly property real marginAppliedZoom: 1 + ((appliedZoom-1) * abilityItem.abilities.parabolic.factor.marginThicknessZoomInPercentage)

            readonly property int proposedItemThickness: abilityItem.abilities.indexer.inMarginsArea ?
                                                             Math.max(16, abilityItem.abilities.metrics.marginsArea.iconSize) :
                                                             abilityItem.abilities.metrics.iconSize

            readonly property int itemNormalTailMargin: abilityItem.abilities.indexer.inMarginsArea ? abilityItem.abilities.metrics.marginsArea.tailThickness : abilityItem.abilities.metrics.margin.tailThickness
            readonly property real tailMargin: Math.round(itemNormalTailMargin * marginAppliedZoom)

            property real newTempSize: {
                if (parabolicItem.opacity === 1 ) {
                    return Math.min(basicScalingLength, basicScalingThickness);
                } else {
                    return Math.max(basicScalingLength, basicScalingThickness);
                }
            }

            readonly property Item contentItem: children.length > 0 ? children[0] : null

            Component.onCompleted: {
                if (abilityItem.contentItem && abilityItem.contentItem.parent !== _contentItemContainer) {
                    abilityItem.contentItem.parent = _contentItemContainer;
                }
            }

            Connections {
                target: abilityItem
                function onContentItemChanged() {
                    if (abilityItem.contentItem && abilityItem.contentItem.parent !== _contentItemContainer) {
                        abilityItem.contentItem.parent = _contentItemContainer;
                    }
                }
            }
        } //_contentItemContainer

        //! Latte Side Painting-style if the user chose it
        Loader{
            anchors.fill: _contentItemContainer
            active: abilityItem.isMonochromaticForcedContentItem && abilityItem.monochromizedItem

            sourceComponent: MultiEffect {
                anchors.fill: parent
                colorization: 1.0
                colorizationColor: latteBridge ? latteBridge.palette.textColor : "transparent"
                source: abilityItem.monochromizedItem
            }
        }
        //! Latte Side Painting-style if the user chose it

        ShortcutBadge{
            id: shortcutBadge
            anchors.centerIn: parent
            width: Math.round(abilityItem.abilities.metrics.iconSize * (parabolicItem.hasZoomPerAxis ? parabolicItem.scaleThickness : parabolicItem.zoom))
            height: width
        }

        Loader{
            anchors.fill: _contentItemContainer
            active: abilityItem.abilities.debug.graphicsEnabled

            sourceComponent: Rectangle{
                anchors.fill: parent
                color: "transparent"
                border.color:  "yellow"
                border.width: 1
            }
        }
    }

    function sendEndOfNeedBothAxisAnimation(){
        if (isZoomed) {
            isZoomed = false;
            abilityItem.abilities.animations.needBothAxis.removeEvent(bothAxisZoomEvent);
        }
    }

    onZoomChanged: {
        //! "Direct rendering" means the wave is under way, so dependent
        //! animations (hidden/edge spacers) may jump instead of easing. It used
        //! to be armed by equality with factor.zoom, which the cosine falloff
        //! almost never reaches now — arm it on the first elevated frame
        //! instead, or those spacers fall back to a 3 * animationTime ease and
        //! the dock length lags behind the pointer on every move.
        if (zoom > 1.001 && !abilityItem.abilities.parabolic.directRenderingEnabled) {
            abilityItem.abilities.parabolic.setDirectRenderingEnabled(true);
        }

        if ((zoom > 1) && !isZoomed) {
            isZoomed = true;
            abilityItem.abilities.animations.needBothAxis.addEvent(bothAxisZoomEvent);
        } else if ((zoom == 1) && isZoomed) {
            sendEndOfNeedBothAxisAnimation();
        }
    }

    Connections {
        target: abilityItem
        function onVisibleChanged() {
            if (!abilityItem.visible) {
                //! is mostly used when the user destroys tasks applet from the context menu and both
                //! axis animations should be released in that case
                parabolicItem.sendEndOfNeedBothAxisAnimation();
            }
        }
    }

    Component.onCompleted: {
        if (!LatteCore.WindowSystem.compositingActive) {
            opacity = 1;
        }
    }
}//parabolicItem
