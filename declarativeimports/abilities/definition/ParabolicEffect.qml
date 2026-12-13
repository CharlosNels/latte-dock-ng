/*
    SPDX-FileCopyrightText: 2020 Michail Vourlakos <mvourlakos@gmail.com>
    SPDX-License-Identifier: GPL-2.0-or-later
*/

import QtQuick

import org.kde.plasma.core as PlasmaCore

import "./paraboliceffect" as ParabolicEffectTypes

Item {
    property bool isEnabled: false
    property bool restoreZoomIsBlocked: false

    property int spread: 3

    property ParabolicEffectTypes.Factor factor: ParabolicEffectTypes.Factor{
        zoom: 1.6
        maxZoom: 1.6
        marginThicknessZoomInPercentage: 1.0
    }

    readonly property ParabolicEffectTypes.PrivateProperties _privates: ParabolicEffectTypes.PrivateProperties {
        directRenderingEnabled: false
    }

    property Item currentParabolicItem: null

    //! Dock-level pointer state, published by the containment.
    //!
    //! One pointer and one 0..1 amplitude drive the whole dock: the script
    //! launcher, the tray icons and the task strip all magnify from the same
    //! value, so an applet can not run a hover animation of its own while its
    //! neighbours stay at rest. The position is in scene coordinates, which
    //! every applet can map into its own space without knowing the dock's item
    //! tree.
    property bool dockWaveActive: false
    property real dockWaveSceneX: 0
    property real dockWaveSceneY: 0
    property real dockWaveAmplitude: 0

    //! Magnification of an item `distanceInIcons` away from the pointer, scaled
    //! by the dock-wide amplitude. The task strip's own wave uses the same
    //! kernel, so an applet and a task icon at the same distance are the same
    //! size, at the same moment.
    function waveScaleAt(distanceInIcons, amplitude) {
        var zoom = factor.zoom;
        if (!isFinite(zoom) || zoom <= 1 || !(amplitude > 0)) {
            return 1;
        }
        var radius = magnifyRadius;
        var t = Math.min(1, Math.abs(distanceInIcons) / radius);
        var kernel = 1 - t * t * t * (10 + t * (-15 + 6 * t));
        var scale = 1 + (zoom - 1) * kernel * Math.min(1, amplitude);
        return (scale < 1.0001) ? 1 : scale;
    }

    signal sglClearZoom();
    signal sglUpdateLowerItemScale(int delegateIndex, variant newScales);
    signal sglUpdateHigherItemScale(int delegateIndex, variant newScales);

    // Guard against accidental recursive re-entry in parabolic signal relays.
    property int relayDepth: 0
    readonly property int maxRelayDepth: 160

    function tryEnterRelay() {
        if (relayDepth >= maxRelayDepth) {
            return false;
        }

        relayDepth = relayDepth + 1;
        return true;
    }

    function leaveRelay() {
        relayDepth = Math.max(0, relayDepth - 1);
    }

    //! Magnification neighbourhood radius, expressed in icon units. The three
    //! spread presets (3/5/7) cover 2/3/4 icons per side, chosen so the adjacent
    //! icon keeps the size the old linear ramp gave it while the wave gains a
    //! smooth tail outside it. The falloff is defined against this radius
    //! instead of against an item index, which is what makes the wave
    //! continuous while the pointer crosses an item.
    readonly property real magnifyRadius: Math.max(1, spread / 2 + 0.5)

    //! Relay depth: how many delegates per side receive a scale. Rounded up so
    //! the outermost item covered by the cosine is always addressed.
    readonly property int _spreadSteps: Math.max(1, Math.ceil(magnifyRadius))

    //! Spring presets, ported from win-vivid-bar (src/core/SpringSystem.cpp)
    //! and hardened for a dock whose layout follows the value.
    //!
    //! Hover is critically damped (zeta ~= 1.0) at omega_n ~= 70 rad/s: 90% of
    //! the magnification in ~56 ms, about three frames at 60 Hz, so the wave
    //! reads as tracking the pointer instead of animating towards it. The
    //! underdamped preset the reference uses looks livelier in isolation, but
    //! here the slot width feeds the layout, so it would show as a 1 px shimmer.
    //! Rest stays softer so leaving the dock does not snap.
    readonly property real springStiffness: 10000
    readonly property real springDamping: 200
    readonly property real springMass: 1
    readonly property real restSpringStiffness: 800
    readonly property real restSpringDamping: 56

    //! Settlement thresholds. Scale values are ~1..3, so these are far below a
    //! visible step while stopping the animation promptly.
    readonly property real springValueThreshold: 0.0005
    readonly property real springVelocityThreshold: 0.005

    //! Fisheye falloff: factor.zoom at distance 0, reaching 1.0 with zero
    //! first and second derivatives at the radius edge. Distances are icon
    //! units measured from the pointer, not from the hovered item's index, so
    //! the peak travels with the cursor instead of being pinned onto one item.
    //!
    //! The kernel is the quintic smootherstep the task strip's shared wave uses
    //! (parabolicwave.js, ported from NextKDE): an applet and a task icon are
    //! the same size, so they must magnify with the same profile. A cosine here
    //! made the launcher spread its neighbours slightly wider than the task
    //! icons did, which read as two different effects on one dock.
    function scaleAtDistance(distanceInIcons) {
        var zoom = factor.zoom;

        //! A non-finite magnification (for example iconSize still zero while
        //! the metrics settle) must not propagate into item sizes: it would
        //! turn every icon into a NaN geometry that never recovers.
        if (!isFinite(zoom) || zoom <= 1) {
            return 1;
        }

        var radius = magnifyRadius;
        var t = Math.min(1, Math.abs(distanceInIcons) / radius);
        var kernel = 1 - t * t * t * (10 + t * (-15 + 6 * t));
        var scale = 1 + (zoom - 1) * kernel;

        //! Values indistinguishable from rest must compare equal to it: items
        //! use strict equality with 1 to decide whether they are zoomed, and a
        //! residual 1.000001 would keep them "zoomed" forever. 0.01% of an icon
        //! is below a hundredth of a pixel.
        return (scale < 1.0001) ? 1 : scale;
    }

    function applyParabolicEffect(itemIndex, itemMousePosition, itemLength) {
        var percentage = (itemLength > 0)
                ? Math.max(0, Math.min(1, itemMousePosition / itemLength))
                : 0.5;

        //! Icon k occupies [k, k+1] in icon units, its center is k+0.5, and the
        //! pointer sits at itemIndex+percentage.
        var pointer = itemIndex + percentage;
        var selfScale = scaleAtDistance(pointer - (itemIndex + 0.5));

        //! Neighbouring scales, nearest first: the relay consumes newScales[0]
        //! for the adjacent item and forwards the rest outwards.
        var lowerScales = [];
        var higherScales = [];

        for (var i = 1; i <= _spreadSteps; ++i) {
            lowerScales.push(scaleAtDistance(i - 0.5 + percentage));
            higherScales.push(scaleAtDistance(i + 0.5 - percentage));
        }

        lowerScales.push(1); //! clearing
        higherScales.push(1); //! clearing

        var reversed = Qt.application.layoutDirection === Qt.RightToLeft && (plasmoid.formFactor === PlasmaCore.Types.Horizontal);

        if (reversed) {
            var temp = lowerScales;
            lowerScales = higherScales;
            higherScales = temp;
        }

        sglUpdateHigherItemScale(itemIndex+1, higherScales);
        sglUpdateLowerItemScale(itemIndex-1, lowerScales);

        return {selfScale: selfScale, leftScale: lowerScales[0], rightScale: higherScales[0]};
    }

    //! Symplectic Euler spring step, the integrator win-vivid-bar uses for its
    //! icon scale. `state` is a plain JS object owned by the calling item
    //! ({ value, velocity }) and is mutated in place so no allocation happens
    //! per frame. Returns true once the spring has settled, with the state
    //! snapped exactly onto the target so equality checks on zoom keep working
    //! at rest.
    //! `stiffnessOverride`/`dampingOverride` let a caller that is not a zoom
    //! value (the containment's reserved band, 0..1) use the same presets: the
    //! zoom-vs-rest switch below is keyed on the target being a magnification
    //! factor, which does not hold for every spring in the dock.
    function integrateSpring(state, dt, target, stiffnessOverride, dampingOverride) {
        //! Fail safe: one non-finite value would poison every later step (NaN
        //! sticks), leaving the item at an impossible size for good.
        if (!isFinite(state.value) || !isFinite(state.velocity) || !isFinite(target)) {
            state.value = isFinite(target) ? target : 1;
            state.velocity = 0;
            return true;
        }

        if (Math.abs(state.value - target) < springValueThreshold
                && Math.abs(state.velocity) < springVelocityThreshold) {
            state.value = target;
            state.velocity = 0;
            return true;
        }

        var stiffness = isFinite(stiffnessOverride) ? stiffnessOverride
                                                    : ((target > 1.0001) ? springStiffness : restSpringStiffness);
        var damping = isFinite(dampingOverride) ? dampingOverride
                                                : ((target > 1.0001) ? springDamping : restSpringDamping);
        var total = Math.min(Math.max(dt, 0.001), 0.05);

        //! Symplectic Euler is only stable while step * omega_n stays below 2.
        //! A stiff spring plus a dropped frame (dt is clamped to 50 ms) would
        //! otherwise diverge and fling the icon off the dock, so advance the
        //! frame in fixed sub-steps of at most a quarter period.
        var omega = Math.sqrt(stiffness / springMass);
        const maxStep = 0.25 / omega;
        var remaining = total;

        while (remaining > 0.000001) {
            var step = Math.min(maxStep, remaining);

            //! Semi-implicit (symplectic) Euler: update the velocity first, then
            //! advance the position with the new velocity.
            var displacement = state.value - target;
            var springForce = -stiffness * displacement;
            var dampingForce = -damping * state.velocity;
            var acceleration = (springForce + dampingForce) / springMass;

            state.velocity += acceleration * step;
            state.value += state.velocity * step;

            remaining -= step;
        }

        if (Math.abs(state.value - target) < springValueThreshold
                && Math.abs(state.velocity) < springVelocityThreshold) {
            state.value = target;
            state.velocity = 0;
            return true;
        }

        return false;
    }
}
