// Kenai Switch confirm screen. Designed at 1920x1080 and scaled to the display,
// so it stays the same size on a 4K TV.
import QtQuick
import QtQuick.Window
import QtQuick.Shapes

Window {
    id: win
    visible: true
    visibility: Window.FullScreen
    title: "Kenai Switch"
    color: "#050404"
    Component.onCompleted: requestActivate()

    readonly property color text: "#F4EDE8"
    readonly property color muted: "#A8978E"
    readonly property string display: "Inter Display"

    Rectangle {
        anchors.fill: parent
        gradient: Gradient {
            GradientStop { position: 0.0; color: "#1A0F0C" }
            GradientStop { position: 1.0; color: "#050404" }
        }
    }

    // Keyboard (and Steam Input keyboard layouts): Enter/Space/A = go, Esc/Backspace/B = cancel
    Item {
        anchors.fill: parent
        focus: true
        Keys.onPressed: (e) => {
            if ([Qt.Key_Return, Qt.Key_Enter, Qt.Key_Space, Qt.Key_A].includes(e.key)) kenai.confirm()
            else if ([Qt.Key_Escape, Qt.Key_Backspace, Qt.Key_B].includes(e.key)) kenai.cancel()
            e.accepted = true
        }
    }

    Item {
        id: stage
        width: 1920; height: 1080
        anchors.centerIn: parent
        scale: Math.min(win.width / 1920, win.height / 1080)

        Row {
            x: 72; y: 56; spacing: 14
            Image { source: "file:///usr/share/kenai/art/kenai-icon-512.png"; width: 44; height: 44; smooth: true; mipmap: true }
            Text { text: "K E N A I"; color: win.text; font.pixelSize: 20; font.weight: Font.Bold; anchors.verticalCenter: parent.verticalCenter }
        }

        Rectangle {
            id: card
            width: 880; height: col.implicitHeight + 128; radius: 28
            anchors.centerIn: parent
            color: "#17110F"
            border.color: "#2E221D"; border.width: 1

            Column {
                id: col
                anchors.centerIn: parent
                spacing: 0

                Item {
                    visible: kenai.counting           // notices have no countdown
                    width: 176; height: visible ? 176 : 0
                    anchors.horizontalCenter: parent.horizontalCenter
                    Shape {
                        anchors.fill: parent
                        layer.enabled: true; layer.samples: 8
                        ShapePath {
                            strokeColor: "#2E221D"; strokeWidth: 14; fillColor: "transparent"
                            PathAngleArc { centerX: 88; centerY: 88; radiusX: 78; radiusY: 78; startAngle: 0; sweepAngle: 360 }
                        }
                        ShapePath {
                            strokeColor: kenai.hot; strokeWidth: 14; fillColor: "transparent"; capStyle: ShapePath.RoundCap
                            PathAngleArc { centerX: 88; centerY: 88; radiusX: 78; radiusY: 78; startAngle: -90; sweepAngle: 360 * kenai.progress }
                        }
                    }
                    Text {
                        anchors.centerIn: parent
                        text: kenai.remaining
                        color: win.text; font.family: win.display; font.pixelSize: 72; font.weight: Font.ExtraBold
                    }
                }

                Item { width: 1; height: kenai.counting ? 36 : 0 }
                Text {
                    anchors.horizontalCenter: parent.horizontalCenter
                    width: 760; wrapMode: Text.WordWrap; horizontalAlignment: Text.AlignHCenter
                    text: kenai.title
                    color: win.text; font.family: win.display; font.pixelSize: 56; font.weight: Font.ExtraBold
                }
                Item { width: 1; height: 18 }
                Text {
                    anchors.horizontalCenter: parent.horizontalCenter
                    width: 640; wrapMode: Text.WordWrap; horizontalAlignment: Text.AlignHCenter
                    text: kenai.body; color: win.muted; font.pixelSize: 26; lineHeight: 1.3
                }

                Item { width: 1; height: 52 }

                Row {
                    anchors.horizontalCenter: parent.horizontalCenter
                    spacing: 24

                    Rectangle {  // A: primary action (destination color)
                        width: Math.max(300, primaryRow.implicitWidth + 64); height: 84; radius: 16
                        color: kenai.accent
                        border.color: kenai.hot; border.width: 3
                        Row {
                            id: primaryRow
                            anchors.centerIn: parent; spacing: 16
                            Rectangle { width: 40; height: 40; radius: 20; color: kenai.onAccent
                                Text { anchors.centerIn: parent; text: "A"; color: kenai.accent; font.pixelSize: 20; font.weight: Font.Bold } }
                            Text { text: kenai.primary; color: kenai.onAccent; font.pixelSize: 26; font.weight: Font.DemiBold; anchors.verticalCenter: parent.verticalCenter }
                        }
                        MouseArea { anchors.fill: parent; onClicked: kenai.confirm() }
                    }
                    Rectangle {  // B: secondary action (hidden when the screen has none)
                        width: Math.max(220, secondaryRow.implicitWidth + 64); height: 84; radius: 16
                        color: "#2A201C"
                        Row {
                            id: secondaryRow
                            anchors.centerIn: parent; spacing: 16
                            Rectangle { width: 40; height: 40; radius: 20; color: "#E8432A"
                                Text { anchors.centerIn: parent; text: "B"; color: "#FFFFFF"; font.pixelSize: 20; font.weight: Font.Bold } }
                            Text { text: kenai.secondary; color: win.text; font.pixelSize: 26; font.weight: Font.DemiBold; anchors.verticalCenter: parent.verticalCenter }
                        }
                        MouseArea { anchors.fill: parent; onClicked: kenai.cancel() }
                    }
                }
            }
        }
    }
}
