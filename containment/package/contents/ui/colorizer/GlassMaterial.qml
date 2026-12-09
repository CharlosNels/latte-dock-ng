/*
    SPDX-FileCopyrightText: 2026 Latte Dock NG contributors
    SPDX-License-Identifier: GPL-2.0-or-later
*/

import QtQuick

//! Liquid-glass material for the dock's "liquid glass" surface.
//!
//! The backdrop blur behind the dock is provided by the compositor
//! (Effects::updateEffects enables blur-behind for the background mask) and the
//! tint by the fill this item is drawn on top of, so this item must not blur or
//! fill anything itself. It reproduces the lighting half of the reference
//! "LiquidGlassOnQML" shader - directional glow, glow edge band, brightness
//! bias, grain and the silhouette lens - with the values from the tuned panel.
//!
//! The reference also refracts a texture of the scene behind the glass. A dock
//! window is never handed that backdrop, so the refraction band is expressed as
//! a lit silhouette instead; see shaders/glass.frag for the full mapping.
//!
//! shaders/glass.frag is precompiled to glass.frag.qsb because Qt 6 loads
//! shaders from QSB only. Rebuild it with scripts/build-shaders.sh after editing
//! the GLSL; the uniforms below must stay in the same order as the uniform block
//! in the shader.
Item {
    id: glass

    //! Corner radius of the surface that is being covered.
    property real radius: 0
    //! 0 disables the material, 1 is the tuned default.
    property real intensity: 1.0
    //! Direction of the light. A bottom dock is lit from above; a top dock is
    //! lit from below.
    property bool lightFromTop: true

    readonly property real appliedIntensity: Math.max(0, intensity)

    //! Light direction in degrees, screen space (y grows downwards). The
    //! reference panel exposes this as "角度"; it is derived from the dock edge
    //! instead because a dock is lit by the screen edge it sits on.
    readonly property real lightAngle: (glass.lightFromTop ? -90 : 90)

    ShaderEffect {
        anchors.fill: parent
        visible: glass.appliedIntensity > 0 && glass.width > 0 && glass.height > 0
        fragmentShader: Qt.resolvedUrl("shaders/glass.frag.qsb")

        //! Order matters: these properties fill the shader's uniform block in
        //! declaration order.
        //!
        //! The values below are the reference shader's own tuning. The tuned
        //! panel that started this port ("发光宽度 0.69, 发光边缘0 1.0 / -0.82,
        //! 发光聚焦 -0.07, 发光颜色 α 0.14") is a no-op on a bar: the edge band
        //! peaks where the radial term is zero and the colour alpha caps the
        //! result under 1% white, so it renders as a plain darkened fill. Raising
        //! glowColorA, or moving glowEdge0 towards 0.5, brings the rim back.
        property vector2d size: Qt.vector2d(Math.max(1, width), Math.max(1, height))
        property real radius: glass.radius
        //! Circular corners, not a squircle: the compositor blurs exactly the
        //! rounded rectangle below, so a fuller superellipse would put glass
        //! outside the blurred region and expose sharp wallpaper at the corners.
        property real roundness: 2.0
        //! 因子: strength of the lit band on the silhouette.
        property real factor: 0.60 * glass.appliedIntensity
        //! Pow因子: how fast that band falls off inwards.
        property real powFactor: 16
        //! 噪点: grain amplitude.
        property real noise: 0.03
        //! 角度, in radians.
        property real glowAngle: glass.lightAngle * Math.PI / 180
        //! 发光模式: 0 = banded, 1 and 2 = radial/directional mix.
        property real glowPattern: 1
        //! 发光宽度.
        property real glowWeight: 0.38 * glass.appliedIntensity
        //! 发光偏置: negative darkens the slab, positive lifts it.
        property real glowBias: -0.097
        //! 发光边缘0 / 发光边缘1: where the glow band starts and ends.
        property real glowEdge0: 0.5
        property real glowEdge1: -0.5
        //! 发光聚焦: radial <-> directional balance. A positive value tilts the
        //! rim light towards the lit edge, which is what gives a macOS-like slab
        //! its brighter top lip against the dimmer bottom one.
        property real glowFocus: 0.45
        //! 发光颜色 (RGBA). Alpha is a second strength control on top of the
        //! weight, exactly as in the reference.
        property real glowColorR: 1.0
        property real glowColorG: 1.0
        property real glowColorB: 1.0
        property real glowColorA: 0.75
    }
}
