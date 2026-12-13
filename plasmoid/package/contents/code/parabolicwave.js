.pragma library

// Ported from NextKDE's shell/desktop/modules/dock/DockMagnification.mjs.
//
// The dock keeps every icon slot at its resting size; only the painted
// artwork scales. The neighbours are pushed apart by a paint translation whose
// value integrates the same falloff, so the icon geometry never feeds back into
// the wave: no layout pass, no oscillation, and no whole-pixel stepping while
// the pointer slides along the row.

// Quintic smootherstep: a broad centre and zero first/second derivatives at the
// radius edge, so neighbours join the wave gradually instead of at a kink. The
// containment's per-applet zoom uses the same kernel, so an applet (the
// launcher, the tray icon) and a task icon magnify with the same profile.
function influenceAt(distance, radius) {
    var t = Math.min(1, Math.abs(distance) / Math.max(1, radius));
    return 1 - t * t * t * (10 + t * (-15 + 6 * t));
}

// Pixel displacement of a slot `distance` away from the pointer. Two terms, as
// in the reference: the first half-slot is a linear ramp that pays for the
// *peak* icon's own growth (it expands to both sides without moving), and the
// analytic integral of the kernel pays for every grown icon between the pointer
// and this slot. Using the integral alone leaves the icons under the pointer
// under-compensated, which is what let the largest three touch each other
// instead of spreading.
function displacement(distance, radius, pitch, artwork, amount) {
    if (!(amount > 0) || !(radius > 0) || !(pitch > 0) || !(artwork > 0)
            || !isFinite(distance))
        return 0;

    var support = Math.max(1, radius);
    var shoulder = pitch / 2;
    var density = Math.max(0, Math.min(1, artwork / pitch));
    var d = Math.abs(distance);
    var u = Math.min(1, Math.max(0, d - shoulder) / support);
    // Integral of 1 - 10u^3 + 15u^4 - 6u^5, the same kernel as influenceAt.
    var integral = u - u * u * u * u * (2.5 + u * (-3 + u));

    return (distance < 0 ? -1 : 1) * density
        * (Math.min(d, shoulder) + support * integral) * amount;
}

// Exact first-order response for a target held during this frame. Unlike a
// fixed per-frame lerp this follows the same curve at any refresh rate and
// never overshoots, and a changing target is chased without stale velocity.
function advance(current, target, deltaSeconds, responseSeconds, epsilon) {
    var distance = target - current;
    if (Math.abs(distance) <= epsilon)
        return target;
    if (!(deltaSeconds > 0) || !(responseSeconds > 0))
        return current;
    var next = target - distance * Math.exp(-deltaSeconds / responseSeconds);
    return Math.abs(target - next) <= epsilon ? target : next;
}
