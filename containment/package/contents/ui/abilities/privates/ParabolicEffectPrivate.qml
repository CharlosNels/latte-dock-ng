/*
    SPDX-FileCopyrightText: 2020 Michail Vourlakos <mvourlakos@gmail.com>
    SPDX-License-Identifier: GPL-2.0-or-later
*/

import QtQuick

import org.kde.plasma.core as PlasmaCore

import org.kde.latte.abilities.host as AbilityHost

AbilityHost.ParabolicEffect {
    id: parabolic

    property Item animations: null
    property Item debug: null
    property Item layouts: null
    property QtObject view: null
    property QtObject settings: null

    readonly property bool horizontal: plasmoid.formFactor === PlasmaCore.Types.Horizontal

    property bool restoreZoomIsBlockedFromApplet: false
    property int lastParabolicItemIndex: -1

    Connections {
        target: parabolic
        function onRestoreZoomIsBlockedChanged() {
            if (!parabolic.restoreZoomIsBlocked) {
                parabolic.startRestoreZoomTimer();
            } else {
                parabolic.stopRestoreZoomTimer();
            }

        }

        function onCurrentParabolicItemChanged() {
            if (!currentParabolicItem) {
                parabolic.startRestoreZoomTimer();
            } else {
                parabolic.stopRestoreZoomTimer();
            }
        }
    }

    Connections{
        target: parabolic.view && parabolic.view.visibility ? parabolic.view.visibility : root
        ignoreUnknownSignals : true
        function onContainsMouseChanged() {
            if (parabolic.view.visibility.containsMouse) {
                return;
            }

            //! The pointer left the dock entirely: restore immediately. The
            //! intra-dock grace period exists for the gap between two icons,
            //! where waiting lets the neighbour take over the wave; applied when
            //! the dock is left it just freezes the dock for a quarter of a
            //! second before anything reacts, which reads as a stutter.
            parabolic.stopRestoreZoomTimer();
            parabolic.restoreZoomToRest();
        }
    }

    Connections {
        target: parabolic.layouts
        function onContextMenuIsShownChanged() {
            if (!parabolic.layouts.contextMenuIsShown && !restoreZoomTimer.running) {
                parabolic.startRestoreZoomTimer();
            }
        }
    }

    //! do not update during dragging/moving applets inConfigureAppletsMode
    readonly property bool isBindingUpdateEnabled: !(root.dragOverlay && root.dragOverlay.pressed)

    Binding{
        target: parabolic
        property: "restoreZoomIsBlockedFromApplet"
        when: isBindingUpdateEnabled
        value: {
            var grid;

            for (var l=0; l<=2; ++l) {
                if (l===0) {
                    grid = layouts.startLayout;
                } else if (l===1) {
                    grid = layouts.mainLayout;
                } else if (l===2) {
                    grid = layouts.endLayout;
                }

                for (var i=0; i<grid.children.length; ++i){
                    var appletItem = grid.children[i];
                    if (appletItem
                            && appletItem.communicator
                            && appletItem.communicator.parabolicEffectIsSupported
                            && appletItem.communicator.bridge.parabolic.client.local.restoreZoomIsBlocked) {
                        return true;
                    }
                }
            }

            return false;
        }
    }

    //! True while the pointer is anywhere on the dock, padding included.
    readonly property bool pointerIsInsideDock: (parabolic.view && parabolic.view.visibility)
                                                ? parabolic.view.visibility.containsMouse : false

    //! True while the pointer is over the applet row itself (gaps and
    //! separators included), not over the capsule's end padding. The two
    //! paddings outside the row have no item to feed the wave, so a restore
    //! started there must not wait for the icon-to-icon grace period.
    readonly property bool pointerOverItems: {
        if (!parabolic.layouts) {
            return false;
        }

        return (parabolic.layouts.startLayout && parabolic.layouts.startLayout.rowContainsMouse)
                || (parabolic.layouts.mainLayout && parabolic.layouts.mainLayout.rowContainsMouse)
                || (parabolic.layouts.endLayout && parabolic.layouts.endLayout.rowContainsMouse);
    }

    Connections {
        target: parabolic
        //! Moving from an icon into the capsule's end padding must restore at
        //! once. Letting the grace timer run there leaves the icons frozen at
        //! full size while the pointer sits in the padding, which reads as a
        //! stutter. Entering the next icon still cancels the restore: the
        //! timer stays armed on the row and the short interval absorbs the
        //! crossing.
        function onPointerOverItemsChanged() {
            if (!parabolic.pointerOverItems && !parabolic.currentParabolicItem) {
                parabolic.stopRestoreZoomTimer();
                parabolic.restoreZoomToRest();
            }
        }
    }

    function startRestoreZoomTimer(){
        if (restoreZoomIsBlocked) {
            return;
        }

        //! Outside the dock, or outside the item row, there is nothing left to
        //! wait for: the wave is over the moment the pointer leaves. The grace
        //! period only exists for the gap between two items, where the
        //! neighbour has to re-enter first.
        if (!pointerIsInsideDock || !pointerOverItems) {
            restoreZoomToRest();
            return;
        }

        restoreZoomTimer.start();
    }

    function stopRestoreZoomTimer(){
        if (restoreZoomTimer.running) {
            restoreZoomTimer.stop();
        }
    }

    //! Bring every icon back to its resting size right now. Shared by the grace
    //! timer (pointer still inside the dock, between two items) and by the
    //! pointer leaving the dock, which must not wait.
    function restoreZoomToRest() {
        if (parabolic.restoreZoomIsBlocked) {
            return;
        }

        //! While the pointer is inside, an item that already took the wave over
        //! must keep it. Outside the dock a remembered current item is stale —
        //! nothing can be hovered there — so it must not hold the wave back.
        if (currentParabolicItem && parabolic.pointerIsInsideDock) {
            return;
        }

        parabolic.lastParabolicItemIndex = -1;
        parabolic.setDirectRenderingEnabled(false);
        parabolic.sglClearZoom();

        if (debug.timersEnabled) {
            console.log("containment: restore zoom to rest");
        }
    }

    function setDirectRenderingEnabled(value) {
        _privates.directRenderingEnabled = value;
    }

    function setCurrentParabolicItem(item) {
        view.parabolic.currentItem = item;
    }

    function setCurrentParabolicItemIndex(index) {
        if (!directRenderingEnabled
                && lastParabolicItemIndex > -1
                && index > -1
                && Math.abs(lastParabolicItemIndex-index) >=2 ) {
            //! rapid movement
            setDirectRenderingEnabled(true);
        }

        lastParabolicItemIndex = index;
    }

    //!         FIXED-LENGTH WAVE
    //! The containment must not resize while the pointer sweeps the dock. Its
    //! two capsule edges are quantised to whole pixels, so a length that follows
    //! the wave frame by frame reads as a 1 px shimmer on both sides (and the
    //! row, which is re-centred against the capsule, trembles with it).
    //!
    //! The dock therefore keeps a constant length while the wave runs: the
    //! resting length plus one band reserved for the magnification. Icons grow
    //! inside that band and the edges stay exactly where they were.
    //!
    //! The band is tied to the magnification, not to the pointer merely being
    //! somewhere on the capsule. Hovering the capsule's end padding has no item
    //! under it to magnify, so reserving the band there widens the dock with
    //! nothing growing inside; after leaving an icon the same flag also kept the
    //! dock at full width while the icons were already shrinking, which read as
    //! the icons closing first and the capsule following late. The grace timer
    //! below is what keeps the band during an icon-to-icon gap.
    readonly property bool waveIsActive: currentParabolicItem !== null
                                        || restoreZoomTimer.running

    //! Width reserved for the wave. The cosine falloff integrates to one icon
    //! radius per side pair, so `(zoom - 1) * radius` icon slots is the exact
    //! upper bound of the length the icons add when magnified. The small extra
    //! percentage keeps the clamp below out of reach of rounding.
    readonly property real reserveLength: Math.ceil((factor.zoom - 1) * magnifyRadius
                                                    * metrics.totals.length * 1.05) + 4

    //! Content length with every icon at rest. It is refreshed only while the
    //! dock is genuinely settled: latching it while the icons are still shrinking
    //! back (the row is longer than its resting size at that moment) makes the
    //! capsule jump *outward* for one frame before it starts shrinking, which is
    //! the outward blip that used to show up when the pointer left.
    property real restingLength: 0

    readonly property bool canRefreshRestingLength: !waveIsActive && !restoreZoomIsBlocked
                                                    && stretchProgress === 0

    Binding {
        target: parabolic
        property: "restingLength"
        when: parabolic.canRefreshRestingLength && parabolic.layouts && parabolic.layouts.mainLayout
        restoreMode: Binding.RestoreNone
        value: parabolic.layouts.mainLayout.length
    }

    //! Reserve applied, as a 0..1 progress driven by the *same* spring integrator
    //! and presets as the icons. The capsule therefore grows and shrinks with the
    //! icons instead of before or after them: a fixed-duration easing here would
    //! either finish early (capsule closed around still-large icons) or late
    //! (icons back, capsule still wide), and both read as a stutter.
    property real stretchProgress: 0
    property var stretchSpring: ({
        value: 0.0,
        velocity: 0.0
    })
    //! Mirror of stretchSpring.velocity: reading it off the JS object would not
    //! notify the driver's running binding.
    property real stretchVelocity: 0

    readonly property real stretchTarget: (isEnabled && waveIsActive) ? 1 : 0

    FrameAnimation {
        id: stretchSpringDriver
        running: parabolic.stretchProgress !== parabolic.stretchTarget
                 || parabolic.stretchVelocity !== 0
        onTriggered: parabolic.stepStretch(stretchSpringDriver.frameTime)
    }

    function stepStretch(dt) {
        var spring = parabolic.stretchSpring;
        //! Same presets the items use: the fast hover spring while the band
        //! opens, the critically damped rest spring while it closes.
        var stiffness = parabolic.stretchTarget > 0.5 ? parabolic.springStiffness
                                                      : parabolic.restSpringStiffness;
        var damping = parabolic.stretchTarget > 0.5 ? parabolic.springDamping
                                                    : parabolic.restSpringDamping;

        if (parabolic.integrateSpring(spring, dt, parabolic.stretchTarget, stiffness, damping)) {
            parabolic.stretchVelocity = 0;
            parabolic.stretchProgress = parabolic.stretchTarget;
        } else {
            parabolic.stretchVelocity = spring.velocity;
            parabolic.stretchProgress = spring.value;
        }
    }

    //! TIMERS

    //! Timer to check if the mouse is still outside the latteView in order to restore applets scales to 1.0
    Timer{
        id: restoreZoomTimer
        //! Keep a comfortable grace period before clearing the zoom.  At a
        //! separator boundary the top-most neighbour (e.g. an external widget
        //! drawing above the tasks) can briefly own the junction, zoom the
        //! adjacent task and then be pushed away by the resulting layout
        //! growth.  Its onExited nullifies the current item immediately, so a
        //! too-short restore interval would fire sglClearZoom() before the
        //! task that now covers the cursor has re-entered, producing a visible
        //! zoom blip.  A longer interval lets the re-enter cancel the clear.
        //!
        //! The interval also has to outlast View::Parabolic's 150 ms switch lock:
        //! while sweeping horizontally the current item is nullified and the real
        //! owner cannot re-enter until that lock expires. A 150 ms timer would
        //! fire first, clear every target to rest and let the next move event grow
        //! them again — the dock width visibly shaking on every sweep.
        interval: 260

        onTriggered: parabolic.restoreZoomToRest()
    }
}
