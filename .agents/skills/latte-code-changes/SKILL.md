---
name: latte-code-changes
description: Apply Latte Dock NG coding conventions and verify changes to C++, QML, build scripts, packaging, and user help.
---

# Latte code changes

- Follow the [architecture contracts](../../../docs/architecture-contracts.md)
  and nearby code. Give mutable state one owner. Use typed, context-bound
  connections and guard queued work and teardown.
- Use C++20, initialized members, const-correctness, and KDE translations.
  Run `formatter.sh` on changed C++ lines. In QML use explicit typed inputs
  and reactive bindings. Verify generated modules in their intended host.
- Preserve generated dependencies and plugin exports. Review relevant CI and
  packaging when dependencies change.
- **Glass shaders**: Qt 6 loads `ShaderEffect` fragments from QSB only, so the
  Modern dock's glass material ships as a committed
  `containment/package/contents/ui/colorizer/shaders/glass.frag.qsb`. Run
  `scripts/build-shaders.sh` after editing the `.frag` and commit both files;
  `sourcecontracttest` fails when the pair is missing. `ShaderEffect` uniforms
  are bound by declaration order, so a uniform added to the GLSL must be added
  to `GlassMaterial.qml` at the same position.
- Use the [build, test, and QML gates](../../../docs/development-testing-guide.md#required-verification).
  Build with `-j8` where practical. Use the [runtime skill](../latte-runtime-retest/SKILL.md)
  for desktop changes. Run `handbookdocumenttest` for direct handbook edits.
- Prefer local mirrors through overrides. Debian stable and Arch VMs cover
  lower and upper Plasma baselines.
