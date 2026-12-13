/*
    SPDX-FileCopyrightText: 2020 Michail Vourlakos <mvourlakos@gmail.com>
    SPDX-License-Identifier: GPL-2.0-or-later
*/

import QtQuick
import org.kde.plasma.core as PlasmaCore

Item {
    id: _parabolicArea
    signal parabolicEntered(real mouseX, real mouseY);
    signal parabolicMove(real mouseX, real mouseY);
    signal parabolicExited();

    readonly property bool containsMouse: (appletItem.parabolic.currentParabolicItem === _parabolicArea) || parabolicMouseArea.containsMouse

    readonly property bool hasParabolicMessagesEnabled: parabolicAreaLoader.hasParabolicMessagesEnabled
    readonly property bool isParabolicEnabled: parabolicAreaLoader.isParabolicEnabled
    readonly property bool isThinTooltipEnabled: parabolicAreaLoader.isThinTooltipEnabled    

    property real length: root.isHorizontal ? appletItem.width : appletItem.height
    property point lastMousePoint: Qt.point(0, 0)

    MouseArea {
        id: parabolicMouseArea
        anchors.fill: parent
        enabled: visible
        // Do NOT accept button presses — this area exists only for hover /
        // parabolic tracking.  Accepting clicks would swallow them before
        // they reach the underlying applet.
        acceptedButtons: Qt.NoButton
        hoverEnabled: true
        visible: appletItem.parabolicEffectIsSupported
                 && !communicator.indexerIsSupported
                 && !appletItem.isSeparator
                 && !appletItem.isMarginsAreaSeparator

        // Keep the MouseArea always visible (matching ParabolicEventsArea
        // for tasks) so that onPositionChanged delivers synchronous parabolic
        // updates.  The C++ Parabolic class still owns enter/exit arbitration
        // and applies a 150 ms switch-interval lock; local position tracking
        // avoids the QueuedConnection round-trip and keeps the wave animation
        // smooth during rapid cross-icon mouse movement.
        //
        // VisibilityManager.qml tries to workaround faulty onEntered() signals from this MouseArea
        // by specifying inputThickness when ParabolicEffect is applied. (inputThickness->animated scenario)
        //
        // Such is a case is when dock is at the bottom and user moves its
        // mouse at top edge of parabolized item. When mouse exits
        // slightly ParabolicMouseArea this mousearea here gets a mouseEntered
        // signal even though it should not and immediately gets also
        // a mouseExited signal to correct things. This happens exactly
        // after Paraboli.sglClearZoom() signal has been triggered.

        onEntered: {
            // Locked widgets (widget zoom disabled) must not claim the
            // current parabolic item: they are excluded from the wave, so
            // the neighbouring task keeps a clean enter/exit cycle.
            if (!appletItem.appletZoomIsLocked) {
                appletItem.parabolic.setCurrentParabolicItem(_parabolicArea);
            }

            if (isParabolicEnabled) {
                var vIndex = appletItem.indexer.visibleIndex(index);
                appletItem.parabolic.setCurrentParabolicItemIndex(vIndex);
            }

            if (isThinTooltipEnabled && !(isSeparator || isSpacer || isMarginsAreaSeparator)) {
                appletItem.thinTooltip.show(appletItem.tooltipVisualParent, applet.title);
            }

            if (restoreAnimation.running) {
                restoreAnimation.stop();
            }
        }

        onPositionChanged: {
            if (!appletItem.appletZoomIsLocked && appletItem.parabolic.currentParabolicItem !== _parabolicArea) {
                appletItem.parabolic.setCurrentParabolicItem(_parabolicArea);

                if (isParabolicEnabled) {
                    var pvIndex = appletItem.indexer.visibleIndex(index);
                    appletItem.parabolic.setCurrentParabolicItemIndex(pvIndex);
                }
            }

            if (isParabolicEnabled) {
                _parabolicArea.parabolicMove(mouseX, mouseY);
            }
        }

        onExited: {
            if (isThinTooltipEnabled) {
                appletItem.thinTooltip.hide(appletItem.tooltipVisualParent);
            }

            if (appletItem.parabolic.currentParabolicItem === _parabolicArea) {
                appletItem.parabolic.setCurrentParabolicItem(null);
            }
            _parabolicArea.parabolicExited();
        }
    }

    onParabolicEntered: function(mouseX, mouseY) {
        lastMousePoint = Qt.point(mouseX, mouseY);

        //! This area sits above the applet, so it is the one hover witness that
        //! survives an applet taking the hover for itself (the containment's own
        //! hover handler, above the applets, does not). Report the pointer to the
        //! dock wave so the whole row magnifies from one position.
        parabolic.setDockPointerFromItem(_parabolicArea, mouseX, mouseY,
                                         "applet:" + appletItem.index, true);

        if (isThinTooltipEnabled && !(isSeparator || isSpacer || isMarginsAreaSeparator)) {
            appletItem.thinTooltip.show(appletItem.tooltipVisualParent, applet.title);
        }

        if (restoreAnimation.running) {
            restoreAnimation.stop();
        }

        if (!appletItem.myView.isShownFully
                || appletItem.originalAppletBehavior
                || !appletItem.parabolicEffectIsSupported
                || communicator.requires.parabolicEffectLocked
                || communicator.indexerIsSupported) {
            return;
        }

        if (isParabolicEnabled) {
            if (root.isHorizontal){
                appletItem.layouts.currentSpot = Math.round(mouseX);
                calculateParabolicScales(mouseX);
            } else{
                appletItem.layouts.currentSpot = Math.round(mouseY);
                calculateParabolicScales(mouseY);
            }
        }
    }

    onParabolicMove: function(mouseX, mouseY) {
        lastMousePoint = Qt.point(mouseX, mouseY);
        parabolic.setDockPointerFromItem(_parabolicArea, mouseX, mouseY,
                                         "applet:" + appletItem.index, true);

        if (!appletItem.myView.isShownFully
                || appletItem.originalAppletBehavior
                || !appletItem.parabolicEffectIsSupported
                || communicator.requires.parabolicEffectLocked
                || communicator.indexerIsSupported) {
            return;
        }

        if (isParabolicEnabled) {
            //! No rest/full-zoom gate: with the cosine falloff the hovered applet
            //! is only at factor.zoom exactly at its center, and the spring keeps
            //! zoomScale mid-flight, so gating on those states would freeze the
            //! wave. The pixel-sensitivity check below still limits the work.
            if (root.isHorizontal){
                var step = Math.abs(appletItem.layouts.currentSpot-mouseX);
                if (step >= appletItem.animations.hoverPixelSensitivity){
                    appletItem.layouts.currentSpot = Math.round(mouseX);
                    calculateParabolicScales(mouseX);
                }
            }
            else{
                var step = Math.abs(appletItem.layouts.currentSpot-mouseY);
                if (step >= appletItem.animations.hoverPixelSensitivity){
                    appletItem.layouts.currentSpot = Math.round(mouseY);
                    calculateParabolicScales(mouseY);
                }
            }
        }
    }

    onParabolicExited: {
        if (isThinTooltipEnabled) {
            appletItem.thinTooltip.hide(appletItem.tooltipVisualParent);
        }

        //! The dock keeps the wave for a short grace so an applet-to-applet
        //! crossing does not collapse the row on the gap.
        parabolic.setDockPointerFromItem(_parabolicArea, 0, 0,
                                         "applet:" + appletItem.index, false);
    }

    Connections{
        target: appletItem.myView

        //! During dock sliding-in because the parabolic effect isn't triggered
        //! immediately but we wait first the dock to go to its final normal
        //! place we might miss the activation of the parabolic effect.
        //! By catching that signal we are trying to solve this.
        function onIsShownFullyChanged() {
            if (appletItem.myView.isShownFully && _parabolicArea.containsMouse) {
                _parabolicArea.parabolicMove(_parabolicArea.lastMousePoint.x, _parabolicArea.lastMousePoint.y);
            }
        }
    }

    function calculateParabolicScales(currentMousePosition){
        if (parabolic.factor.zoom===1 || parabolic.restoreZoomIsBlocked || appletItem.appletZoomIsLocked) {
            return;
        }

        if (wrapper.dockWaveOwned) {
            //! An icon-sized applet is an icon like the task icons next to it,
            //! and the dock owns its magnification: one pointer and one
            //! amplitude for the whole dock drive its scale, exactly like the
            //! task strip's own wave (see the containment's parabolic abilities).
            //! Writing a scale here as well would put the applet on a second
            //! curve: its spring is ten milliseconds, so it reached full size
            //! in a single frame, over a neighbour that never moved.
            return;
        }

        if (wrapper.zoomScale === 1
                && (appletItem.firstAppletInContainer || appletItem.lastAppletInContainer)) {
            //! A wide widget at the end of the row cannot be approached from
            //! outside the dock, so its first hover samples towards the centre
            //! and its neighbours pick the wave up faster.
            var substep = length/4;
            var center = length/2;
            currentMousePosition = Math.min(Math.max(currentMousePosition, center-substep), center+substep);
        }

        //use the new parabolic effect manager in order to handle all parabolic effect messages
        var scales = parabolic.applyParabolicEffect(index, currentMousePosition, length);
        //! The hovered applet is no longer pinned to the maximum zoom: the
        //! falloff peak follows the pointer, so it reaches factor.zoom only at
        //! the applet's centre.
        wrapper.zoomScaleTarget = scales.selfScale;
    } //scale


    function updateScale(nIndex, nScale){
        //! Icon-sized applets are driven by the dock's wave; a per-index relay
        //! value from a neighbour would fight it on every cross-applet move.
        if (wrapper.dockWaveOwned) {
            return;
        }

        if(appletItem && (appletItem.index === nIndex) /*&& !appletItem.containsMouse*/){ /*disable it in order to increase parabolic effect responsiveness*/
            if ((parabolicEffectIsSupported && !appletItem.originalAppletBehavior && !appletItem.communicator.indexerIsSupported)
                    && applet
                    && (appletItem.status !== PlasmaCore.Types.HiddenStatus || appletItem.keepVisibleOnHiddenStatus)
                    && !appletItem.appletZoomIsLocked) {
                wrapper.zoomScaleTarget = Math.max(1, nScale);
            }
        }
    }

    function sltUpdateItemScale(delegateIndex, newScales, islower) {
        if (!parabolic.tryEnterRelay()) {
            return;
        }

        try {
        var ishigher = !islower;
        var clearrequestedfromlastacceptedsignal = (newScales.length===1) && (newScales[0]===1);
        var sideindex = islower ? appletItem.index-1 : appletItem.index+1;

        if (delegateIndex === appletItem.index) {
            if (communicator.parabolicEffectIsSupported) {
                if (islower) {
                    communicator.bridge.parabolic.client.hostRequestUpdateLowerItemScale(newScales);
                } else {
                    communicator.bridge.parabolic.client.hostRequestUpdateHigherItemScale(newScales);
                }
                return;
            }

            if (newScales.length <= 0) {
                return
            }

            // Locked widgets (widget zoom disabled) are excluded from the
            // wave: do not consume or forward scales so the wave never
            // includes them and the neighbouring task keeps a clean
            // restore cycle.
            const { appletZoomIsLocked, isSpacer } = appletItem;
            if (appletZoomIsLocked && !isSpacer) {
                return;
            }

            var nextscales = newScales.slice();                                                          //first copy scales in order to not touch referenced/same array to other slots

            // Layout spacers relay the full stack to the next real widget.
            if (!appletItem.isSeparator && !appletItem.isMarginsAreaSeparator && !isSpacer && !appletItem.isHidden) {
                updateScale(delegateIndex, nextscales[0]);                                               //apply scale
                nextscales.splice(0, 1);                                                                 //remove accepted and previously applied scale

                if ((nextscales.length===1) && (nextscales[0]===1)) {                                    //send clearrequestedfromlastacceptedsignal to inform neighbours in that direction to release zoom
                    if (islower) {
                        parabolic.sglUpdateLowerItemScale(sideindex, nextscales);
                    } else {
                        parabolic.sglUpdateHigherItemScale(sideindex, nextscales);
                    }
                    return;
                }
            }

            if (!clearrequestedfromlastacceptedsignal) {              //send remaining scales in the stack as long as this is not the clearrequestedfromlastacceptedsignal, in order to not send twice
                if (islower) {
                    parabolic.sglUpdateLowerItemScale(appletItem.index-1, nextscales);
                } else {
                    parabolic.sglUpdateHigherItemScale(appletItem.index+1, nextscales);
                }
            }
        } else if (islower && clearrequestedfromlastacceptedsignal && (appletItem.index < delegateIndex)) { //accept requestedfromlastacceptedsignal in lower direction if that is the case
            if (communicator.parabolicEffectIsSupported) {
                communicator.bridge.parabolic.client.hostRequestUpdateLowerItemScale(newScales);
            } else {
                updateScale(appletItem.index, 1);
            }
        } else if (ishigher && clearrequestedfromlastacceptedsignal && (appletItem.index > delegateIndex)) { //accept requestedfromlastacceptedsignal in higher direction if that is the case
            if (communicator.parabolicEffectIsSupported) {
                communicator.bridge.parabolic.client.hostRequestUpdateHigherItemScale(newScales);
            } else {
                updateScale(appletItem.index, 1);
            }
        }
        } finally {
            parabolic.leaveRelay();
        }
    }


    function sltUpdateLowerItemScale(delegateIndex, newScales) {
        var islower = true;
        sltUpdateItemScale(delegateIndex, newScales, islower);
    }

    function sltUpdateHigherItemScale(delegateIndex, newScales) {
        var ishigher = false;
        sltUpdateItemScale(delegateIndex, newScales, ishigher);
    }

    Component.onCompleted: {
        parabolic.sglUpdateLowerItemScale.connect(sltUpdateLowerItemScale);
        parabolic.sglUpdateHigherItemScale.connect(sltUpdateHigherItemScale);
    }

    Component.onDestruction: {
        parabolic.sglUpdateLowerItemScale.disconnect(sltUpdateLowerItemScale);
        parabolic.sglUpdateHigherItemScale.disconnect(sltUpdateHigherItemScale);
    }
}
