#!/usr/bin/env bash
# Precompile the containment's GLSL shaders to Qt's QSB format.
#
# Qt 6 loads ShaderEffect fragment shaders from QSB only, and the generated
# glass.frag.qsb is committed next to its source because the Qt ShaderTools CMake
# package is not part of every supported build environment. Run this after
# editing any .frag under containment/package/contents/ui/colorizer/shaders/ and
# commit both files together; the source contract test fails when a .frag has no
# matching .qsb.
#
# Usage: scripts/build-shaders.sh

set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
shader_dir="${root}/containment/package/contents/ui/colorizer/shaders"

# Fedora installs qsb under the Qt libexec directory, Debian/Ubuntu as qsb6 or
# qsb, and some distributions put a broken Qt5 qtchooser wrapper on PATH.
qsb=""
for candidate in "$(command -v qsb6 || true)" /usr/lib/qt6/bin/qsb /usr/lib64/qt6/bin/qsb "$(command -v qsb || true)"; do
    if [[ -n "${candidate}" && -x "${candidate}" ]]; then
        qsb="${candidate}"
        break
    fi
done

if [[ -z "${qsb}" ]]; then
    echo "[!] qsb not found. Install the Qt Shader Tools package (Fedora: qt6-qtshadertools)." >&2
    exit 1
fi

shopt -s nullglob
frags=("${shader_dir}"/*.frag)
if [[ ${#frags[@]} -eq 0 ]]; then
    echo "[!] No .frag shaders found in ${shader_dir}" >&2
    exit 1
fi

for frag in "${frags[@]}"; do
    echo "[*] Compiling $(basename "${frag}")"
    # 300 es + 330 cover the OpenGL backends Qt Quick uses on Wayland; the HLSL
    # and MSL variants keep the committed QSB usable on the other platforms.
    "${qsb}" --glsl "300 es,330" --hlsl 50 --msl 12 -o "${frag}.qsb" "${frag}"
done

echo "[+] Shaders compiled."
