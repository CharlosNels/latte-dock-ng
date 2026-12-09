# Architecture contracts

- `Corona` coordinates services, `View` composes per-view behavior, and QML
  owns presentation. Layout coordination and containment applet arrangement
  have separate owners. Give shared state one authority and define ownership,
  invalidation, cancellation, and teardown. Trace persisted settings, QML
  names, IPC, and install paths before changing them.
- Dock/Panel and Modern/Classic are independent presets in one editor with
  one configuration per view. Explicit switches write shared settings.
  Dock/Panel keeps screen, edge, widgets, and order. Reload applies no preset.
  Panel behavior follows the effective type. Modern/Classic share controls.
  Use the saved style for older layouts with unset options and verify parity
  for equivalent settings.
- The blueprint pencil gates widget reordering and Justify handles in Dock and
  Panel. Turning it off cancels pending reordering.
  The containment layout manager previews drag changes and saves only on drop.
  Widget Explorer insertion and task sorting use independent paths. Ruler arrows
  and wheel input share the same bounded length operation.
- Position Wayland Plasma popups through `PlasmaQuick::Dialog::adjustGeometry()`.
  The compositor can ignore raw `QWindow::setPosition()`.
  [Dialog adapter](../declarativeimports/core/dialog.cpp)
- Parabolic zoom splits into math and motion. `definition/ParabolicEffect.qml`
  owns the cosine falloff and the spring integrator; each item
  (`ParabolicItem`, `ItemWrapper`) owns its value and velocity and is the only
  writer of `zoom`/`zoomScale`. Wave updates, zoom restore and task handoffs
  write `zoomTarget`/`zoomScaleTarget`; `snapZoom()`/`snapZoomScale()` are
  reserved for resets that must not animate. Never animate the value from a
  second animation or the spring and the animation fight per frame.
- The containment keeps a **constant length** while the wave runs. Item slots
  grow (that is how neighbours are pushed apart), so a capsule that followed
  them would move both dock edges on every spring frame; rounded to whole
  pixels that reads as a 1 px shimmer, and the row — centred against the
  capsule — trembles with it. `ParabolicEffectPrivate` latches the resting
  content length while the dock is settled, reserves one cosine falloff
  (`(zoom - 1) * magnifyRadius` icon slots, the exact integral of the falloff),
  and exposes `stretchedLength` for the active wave; `MultiLayered.length` must
  go through `heldContentLength()` and never use the live content length alone.
  Magnified icons therefore grow inside a fixed frame.
- The reserved band is driven by the **icons' own spring** (`integrateSpring`),
  not by a fixed easing: a timed curve either closes the capsule around icons
  that are still large or keeps it wide after they are back, and both read as a
  stutter. Leaving the dock restores at once — the grace timer only exists for
  the gap between two items.
- Dock slide (auto-hide and the "avoid active windows" dodge) leaves with an
  accelerating curve and arrives with an inward overshoot; a single quad curve
  at the full duration reads as constant speed. Both durations stay proportional
  to the user's duration setting.
