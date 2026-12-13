/*
    SPDX-FileCopyrightText: 2020 Michail Vourlakos <mvourlakos@gmail.com>
    SPDX-License-Identifier: GPL-2.0-or-later
*/

import QtQuick

BridgeItem {
    id: parabolicBridge

    function clientRequestUpdateLowerItemScale(newScales) {
        host.sglUpdateLowerItemScale(appletIndex-1, newScales);
    }

    function clientRequestUpdateHigherItemScale(newScales) {
        host.sglUpdateHigherItemScale(appletIndex+1, newScales);
    }

    //! A strip that owns its own hover area reports its pointer to the dock.
    //! The containment's own hover handler sits above the applets and can not
    //! see the pointer once an applet (or a handler in it) takes the hover, so
    //! the pointer travels here as a signal, the same way sglClearZoom does.
    Connections {
        target: client ? client : null

        function onSglPublishPointer(sceneX, sceneY, active) {
            if (host) {
                //! The strip is a second witness on the same applet, so it must
                //! not share the applet's source id. The applet's own hover area
                //! covers the whole applet, including the dock's edge margin, and
                //! keeps the pointer while it sits on that margin; this strip only
                //! covers the row and reports "not hovered" on every frame below
                //! it. With one id the two deleted each other's source at frame
                //! rate: the wave dropped, the applet shrank out from under a
                //! pointer that never moved, the hover witness re-entered, and the
                //! magnification rang two or three times before the geometry
                //! settled. Distinct ids let both witnesses coexist, and the dock
                //! still ends the wave once the last one of them leaves.
                host.noteDockSource("strip:" + appletIndex, sceneX, sceneY, active);
            }
        }
    }

  /*Be Careful, needs to be considered how to not create
    endless recursion because each one calls the other.
    If client in inside a container and as such is using
    a parabolic host then the parabolic host clearZoom signal
    should be called when needed.

    Connections {
        target: client ? client : null
        function onSglClearZoom() {
            if (parabolicBridge.host) {
                parabolicBridge.host.sglClearZoom();
            }
        }
    }*/

    Connections {
        target: host ? host : null
        function onSglClearZoom() {
            if (parabolicBridge.client) {
                parabolicBridge.client.sglClearZoom();
            }
        }
    }
}
