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

    //! One scan over the applet row answers both questions the containment has
    //! about its applets: whether any of them blocks the zoom restore, and
    //! whether any of them is running its own shared magnification wave (a task
    //! strip keeps its slots and reserves the band itself, so `currentParabolicItem`
    //! stays null and only the applet knows). Scanning once keeps the dock from
    //! walking every applet twice per change.
    readonly property var _appletRowState: {
        var grid;
        var restoreBlocked = false;
        var waveActive = false;

        for (var l=0; l<=2; ++l) {
            if (l===0) {
                grid = layouts.startLayout;
            } else if (l===1) {
                grid = layouts.mainLayout;
            } else if (l===2) {
                grid = layouts.endLayout;
            }

            if (!grid || !grid.children) {
                continue;
            }

            for (var i=0; i<grid.children.length; ++i){
                var appletItem = grid.children[i];

                if (!appletItem || !appletItem.communicator || !appletItem.communicator.bridge
                        || !appletItem.communicator.bridge.parabolic
                        || !appletItem.communicator.bridge.parabolic.client) {
                    continue;
                }

                var client = appletItem.communicator.bridge.parabolic.client;

                if (client.waveActive) {
                    waveActive = true;
                }

                if (appletItem.communicator.parabolicEffectIsSupported
                        && client.local.restoreZoomIsBlocked) {
                    restoreBlocked = true;
                }
            }
        }

        return { restoreBlocked: restoreBlocked, waveActive: waveActive };
    }

    Binding{
        target: parabolic
        property: "restoreZoomIsBlockedFromApplet"
        when: isBindingUpdateEnabled
        value: parabolic._appletRowState.restoreBlocked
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

        //! A task strip that runs its own shared wave owns the zoom of *its*
        //! icons: its delegates ignore this clear while their amplitude is up
        //! (BasicItem.slotClearZoom) and settle themselves when the pointer
        //! leaves. The clear must still run for everything else on the dock: an
        //! applet that hands the pointer to the strip (the launcher next to it)
        //! is no longer the current item, and returning here for the whole dock
        //! left it magnified for as long as the strip's wave ran.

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

    //! ONE WAVE FOR THE WHOLE DOCK
    //!
    //! The containment owns the pointer and the amplitude; every icon-sized
    //! applet (the launcher, the tray) and the task strip magnify from them.
    //! Before this, the launcher ran a hover animation of its own: it reached
    //! its full size in one frame (its spring is ten milliseconds), it grew
    //! over its neighbour because nothing moved that neighbour, and it never
    //! reacted to a pointer that was on the task icons next to it.
    //!
    //! The pointer arrives from the applets themselves: each one's parabolic
    //! area sits above the applet and reports its moves, and the task strip
    //! reports through the abilities bridge. A handler on the containment root
    //! can not do this job: hover reaches ancestors only while nothing below
    //! accepted it, so it went blind over the launcher - an applet that takes
    //! the hover for itself - and the dock read that as the pointer leaving and
    //! collapsed.
    //!
    //! The position lives in scene coordinates (`dockWaveSceneX/Y`, from the
    //! shared definition) so an applet, the strip and the containment all agree
    //! without sharing item trees.
    property real dockWaveTarget: 0

    //! Time constants, the same the task strip uses: growing tracks the pointer,
    //! and shrinking is what the eye reads as the dock closing.
    readonly property real dockWaveEnterSeconds: 0.06
    readonly property real dockWaveReleaseSeconds: 0.10

    //! True for an icon-sized applet that magnifies: the launcher, a tray icon.
    //! Wide widgets (clock, system tray, menu) keep their own size.
    //!
    //! The check deliberately does not ask whether the applet implements the
    //! parabolic abilities (`communicator.parabolicEffectIsSupported`): the
    //! launcher does not, and it is exactly the applet that has to follow the
    //! wave. What matters is the containment's own support flag - the one that
    //! gives the applet its hover area - plus an icon-sized, non-locked slot.
    function isCompactWaveApplet(appletItem) {
        return appletItem
                && appletItem.parabolicEffectIsSupported
                && !appletItem.indexerIsSupported
                && !appletItem.isSeparator
                && !appletItem.isMarginsAreaSeparator
                && !appletItem.isHidden
                && !appletItem.appletZoomIsLocked
                && appletItem.wrapper
                && appletItem.wrapper.dockWaveOwned;
    }

    //! Grace before the wave lets go: only long enough to absorb an
    //! applet-to-applet crossing, where the leaving side reports first. Anything
    //! longer reads as a standstill: the icons keep their size after the pointer
    //! is already gone.
    readonly property int dockWaveReleaseGraceMs: 60

    //! Pointer sources, by id: an applet's own hover area, and the task strip.
    //! One source leaving must not end the wave while another still holds the
    //! pointer - moving from the task strip onto the launcher reports both in
    //! the same frame, in either order.
    property var dockWaveSources: ({})
    property string dockWaveLastSource: ""

    Connections {
        target: parabolic.view && parabolic.view.visibility ? parabolic.view.visibility : null
        ignoreUnknownSignals: true

        function onContainsMouseChanged() {
            if (!parabolic.view.visibility.containsMouse) {
                parabolic.dockWaveSources = ({});
                parabolic.dockWaveLastSource = "";
                parabolic.dropDockWave();
            }
        }
    }

    Timer {
        id: dockWaveReleaseTimer
        interval: parabolic.dockWaveReleaseGraceMs
        onTriggered: parabolic.dropDockWave()
    }

    function noteDockSource(id, sceneX, sceneY, active) {
        if (!id) {
            return;
        }

        var sources = {};
        var keys = Object.keys(parabolic.dockWaveSources);
        var valid = active && isFinite(sceneX) && isFinite(sceneY);

        //! Copy without the id, then re-insert it last when it is active: the
        //! last key is the source that moved most recently, and its position is
        //! the one the wave peaks on.
        for (var i = 0; i < keys.length; ++i) {
            if (keys[i] !== id) {
                sources[keys[i]] = parabolic.dockWaveSources[keys[i]];
            }
        }
        if (valid) {
            sources[id] = Qt.point(sceneX, sceneY);
        }

        parabolic.dockWaveSources = sources;

        keys = Object.keys(sources);
        var last = keys.length ? keys[keys.length - 1] : "";
        parabolic.dockWaveLastSource = last;

        //! Whether the pointer is on the dock, decided the moment a source
        //! appears or leaves. The amplitude is the *animation* and its exponential
        //! tail takes about a second to land; anything that waits for it (the task
        //! strip did) holds the icons at full size for that second after the
        //! pointer is gone, which is exactly the standstill that was reported.
        parabolic.dockWaveActive = (last !== "");


        if (last === "") {
            //! An applet's hover area reports its exit as soon as the icon it
            //! covers changes size - the cursor did not move, the geometry did.
            //! Dropping the wave there collapsed the whole dock while the pointer
            //! sat still on the launcher. The dock is one surface: as long as the
            //! pointer is inside it, the wave stays up at the last position, and
            //! only leaving the surface ends it.
            if (parabolic.dockWaveTarget !== 0 && !dockWaveReleaseTimer.running) {
                dockWaveReleaseTimer.restart();
            }
            return;
        }

        dockWaveReleaseTimer.stop();

        var point = sources[last];
        parabolic.dockWaveSceneX = point.x;
        parabolic.dockWaveSceneY = point.y;

        if (parabolic.isEnabled && parabolic.dockWaveTarget !== 1) {
            parabolic.dockWaveTarget = 1;
            //! The applets read this to join the wave: the task strip can not
            //! see this containment's pointer, so it has to know that a wave is
            //! running next to it. Without it only the launcher magnified and
            //! the row around it stayed flat, which read as the dock collapsing
            //! whenever the pointer reached the launcher.
            parabolic.dockWaveActive = true;
        }

        //! The pointer also decides *where* the wave peaks, so a move has to
        //! schedule a frame even while the amplitude is already up.
        parabolic.dockWaveDirty = true;
    }

    //! Called by an applet's own hover area, which sits above the applet and is
    //! the only witness that survives an applet taking the hover for itself.
    function setDockPointerFromItem(item, localX, localY, id, active) {
        if (!item || !isFinite(localX) || !isFinite(localY)) {
            return;
        }

        var scene = item.mapToItem(null, localX, localY);
        parabolic.noteDockSource(id, scene.x, scene.y, active !== false);
    }

    function setDockPointer(sceneX, sceneY, inside) {
        parabolic.noteDockSource("dock", sceneX, sceneY, inside);
    }

    function dropDockWave() {
        dockWaveReleaseTimer.stop();
        parabolic.dockWaveActive = false;

        if (parabolic.dockWaveTarget !== 0) {
            parabolic.dockWaveTarget = 0;
            parabolic.dockWaveDirty = true;
        }
    }

    property bool dockWaveDirty: false

    FrameAnimation {
        id: dockWaveDriver
        running: parabolic.dockWaveDirty
                 || parabolic.dockWaveAmplitude !== parabolic.dockWaveTarget

        onTriggered: {
            parabolic.dockWaveDirty = false;
            parabolic.stepDockWave(frameTime);
        }
    }

    function stepDockWave(dt) {
        var target = parabolic.dockWaveTarget;
        var current = parabolic.dockWaveAmplitude;
        var tau = (target > 0.5) ? parabolic.dockWaveEnterSeconds : parabolic.dockWaveReleaseSeconds;
        var delta = Math.min(Math.max(dt, 0), 1 / 30);

        if (!isFinite(current) || !(tau > 0)) {
            parabolic.dockWaveAmplitude = target;
            parabolic.driveCompactApplets(target);
            return;
        }

        var next = target - (target - current) * Math.exp(-delta / tau);
        if (Math.abs(target - next) < 0.001) {
            next = target;
        }

        parabolic.dockWaveAmplitude = next;
        parabolic.driveCompactApplets(next);
    }

    //! Scale every icon-sized applet from its distance to the dock's pointer.
    //! The value is written with `snapZoomScale`: the amplitude above is the
    //! animation, exactly like the task strip, so a second spring here would
    //! lag behind the displacement of the neighbours.
    function driveCompactApplets(amplitude) {
        if (!layouts) {
            return;
        }

        var pitch = Math.max(1, metrics.totals.length);
        var horizontal = parabolic.horizontal;

        for (var l = 0; l <= 2; ++l) {
            var grid = (l === 0) ? layouts.startLayout
                                 : ((l === 1) ? layouts.mainLayout : layouts.endLayout);
            if (!grid || !grid.children) {
                continue;
            }

            for (var i = 0; i < grid.children.length; ++i) {
                var appletItem = grid.children[i];

                if (!isCompactWaveApplet(appletItem)) {
                    continue;
                }

                var scale = 1;

                if (amplitude > 0) {
                    var here = grid.mapFromItem(null, parabolic.dockWaveSceneX, parabolic.dockWaveSceneY);
                    var center = horizontal ? appletItem.x + appletItem.width / 2
                                            : appletItem.y + appletItem.height / 2;
                    var distance = (center - (horizontal ? here.x : here.y)) / pitch;
                    scale = parabolic.waveScaleAt(distance, amplitude);
                }

                appletItem.wrapper.snapZoomScale(scale);
            }
        }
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
    //!
    //! A task strip that runs its own shared wave reports the same state: it
    //! keeps its slots and reserves its band itself, so no applet ever becomes
    //! `currentParabolicItem`, and the dock still has to know that the length it
    //! sees is grown on purpose (the automatic icon sizer would otherwise shrink
    //! the icons towards that band).
    readonly property bool appletWaveActive: parabolic._appletRowState.waveActive

    readonly property bool waveIsActive: currentParabolicItem !== null
                                        || restoreZoomTimer.running
                                        || parabolic.appletWaveActive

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

    //! The task strip reserves its own band through the applet's layout hint
    //! (see the plasmoid's waveReserve), so the capsule simply follows its
    //! contents: a second reserve here would widen the dock by the band twice
    //! and reintroduce the two-state stretch this containment used to run.
    readonly property real stretchTarget: 0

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
