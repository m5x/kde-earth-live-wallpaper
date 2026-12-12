// SPDX-License-Identifier: MIT
// The rendered view. Pure Qt Quick (no Plasma imports), so plain Qt Quick tools can load it.
import QtQuick

Item {
    ShaderEffect {
        objectName: "earthEffect"
        anchors.fill: parent
        fragmentShader: Qt.resolvedUrl("../shaders/earth.frag.qsb")
    }
}
