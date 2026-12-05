// Kenai Assistant: couch chat with Claude / Grok / Gemini.
// Designed at 1920x1080, scaled to the display (4K TV).
// Controller: A send/run · B close/skip · X voice · Y type · LB/RB switch AI
import QtQuick
import QtQuick.Window
import QtQuick.Controls

Window {
    id: win
    visible: true
    visibility: Window.FullScreen
    title: "Kenai Assistant"
    color: "#0B0908"
    Component.onCompleted: { requestActivate(); input.forceActiveFocus() }

    readonly property color ink: "#F4EDE8"
    readonly property color muted: "#A8978E"
    readonly property color line: "#2E221D"
    readonly property color ember: "#E8432A"
    readonly property color hot: "#FF7A3D"

    Connections {
        target: kenai
        function onSendRequested() { if (input.text.trim().length) { kenai.send(input.text); input.text = "" } }
        function onFocusInput() { input.forceActiveFocus() }
        function onChanged() { chat.positionViewAtEnd() }
    }

    Rectangle { anchors.fill: parent
        gradient: Gradient { GradientStop { position: 0; color: "#140C0A" } GradientStop { position: 1; color: "#070505" } } }

    Item {
        width: 1920; height: 1080
        anchors.centerIn: parent
        scale: Math.min(win.width / 1920, win.height / 1080)

        // ---- header
        Row {
            x: 72; y: 48; spacing: 16
            Image { source: "file:///usr/share/kenai/art/kenai-icon-512.png"; width: 52; height: 52; mipmap: true }
            Text { text: "Kenai Assistant"; color: win.ink; font.pixelSize: 34; font.weight: Font.Bold; anchors.verticalCenter: parent.verticalCenter }
        }
        Row {
            anchors.right: parent.right; anchors.rightMargin: 72; y: 52; spacing: 14
            Text { text: "LB"; color: win.muted; font.pixelSize: 20; font.weight: Font.Bold; anchors.verticalCenter: parent.verticalCenter }
            Rectangle {
                width: provName.implicitWidth + 56; height: 48; radius: 24
                color: "#1E1714"; border.color: kenai.providerColor; border.width: 2
                Row { anchors.centerIn: parent; spacing: 10
                    Rectangle { width: 12; height: 12; radius: 6; color: kenai.providerColor; anchors.verticalCenter: parent.verticalCenter }
                    Text { id: provName; text: kenai.providerLabel; color: win.ink; font.pixelSize: 22; font.weight: Font.DemiBold } }
            }
            Text { text: "RB"; color: win.muted; font.pixelSize: 20; font.weight: Font.Bold; anchors.verticalCenter: parent.verticalCenter }
        }

        // ---- conversation
        ListView {
            id: chat
            x: 72; y: 140; width: 1776; height: 740
            clip: true; spacing: 18
            model: kenai.messages
            delegate: Item {
                width: chat.width
                height: bubble.height
                readonly property bool mine: modelData.who === "you"
                readonly property bool sys: modelData.who === "system"
                Rectangle {
                    id: bubble
                    x: mine ? parent.width - width : (sys ? (parent.width - width) / 2 : 0)
                    width: Math.min(body.implicitWidth + 56, sys ? 1300 : 1200)
                    height: body.implicitHeight + 36
                    radius: 20
                    color: mine ? "#3A1A12" : (sys ? "transparent" : "#17110F")
                    border.color: sys ? "transparent" : (mine ? "#6B2A1A" : win.line)
                    Text {
                        id: body
                        x: 28; y: 18; width: Math.min(implicitWidth, (sys ? 1300 : 1200) - 56)
                        text: modelData.text; wrapMode: Text.Wrap
                        color: sys ? win.muted : win.ink
                        font.pixelSize: sys ? 22 : 26; lineHeight: 1.25
                        font.family: modelData.text.indexOf("(exit ") >= 0 ? "monospace" : ""
                    }
                }
            }
        }

        // ---- input
        Rectangle {
            x: 72; y: 904; width: 1776; height: 84; radius: 20
            color: "#120D0B"; border.color: input.activeFocus ? win.hot : win.line; border.width: 2
            TextField {
                id: input
                anchors.fill: parent; anchors.leftMargin: 28; anchors.rightMargin: 220
                background: null; color: win.ink; font.pixelSize: 26
                placeholderText: kenai.isListening ? "Listening… press X to send" : "Ask anything, or press X and talk"
                placeholderTextColor: kenai.isListening ? win.hot : "#6E5F57"
                // Enter = A: runs the pending command if the confirm card is up, else sends
                onAccepted: { if (kenai.pendingCommand.length) kenai.approve(); else if (text.trim().length) { kenai.send(text); text = "" } }
                Keys.onEscapePressed: kenai.close()
                Keys.onTabPressed: kenai.cycle(1)
                Keys.onPressed: (e) => { if (e.key === Qt.Key_M && (e.modifiers & Qt.ControlModifier)) { kenai.voice(); e.accepted = true } }
            }
            Row {
                anchors.right: parent.right; anchors.rightMargin: 24; anchors.verticalCenter: parent.verticalCenter; spacing: 12
                Rectangle { width: 44; height: 44; radius: 22; color: kenai.isListening ? win.ember : "#2A201C"
                    SequentialAnimation on opacity { running: kenai.isListening; loops: Animation.Infinite
                        NumberAnimation { to: 0.45; duration: 500 } NumberAnimation { to: 1; duration: 500 } }
                    Text { anchors.centerIn: parent; text: "X"; color: "#fff"; font.pixelSize: 19; font.weight: Font.Bold } }
                Text { text: kenai.busy ? "thinking…" : (kenai.isListening ? "listening" : "voice"); color: win.muted; font.pixelSize: 20; anchors.verticalCenter: parent.verticalCenter }
            }
        }
        Text {
            x: 72; y: 1008; color: "#6E5F57"; font.pixelSize: 19
            text: "A send   ·   X voice   ·   Y type (Steam + X for keyboard)   ·   LB / RB switch AI   ·   B close"
        }

        // ---- confirm card: nothing runs until A
        Rectangle {
            visible: kenai.pendingCommand.length > 0
            anchors.fill: parent; color: "#B3000000"
            MouseArea { anchors.fill: parent }
            Rectangle {
                width: 1100; height: card.implicitHeight + 112; radius: 28
                anchors.centerIn: parent; color: "#17110F"; border.color: win.line
                Column {
                    id: card
                    anchors.centerIn: parent; spacing: 26; width: 960
                    Text { text: "Run this command?"; color: win.ink; font.pixelSize: 44; font.weight: Font.ExtraBold }
                    Text { width: parent.width; wrapMode: Text.Wrap; color: win.muted; font.pixelSize: 22
                        text: "Suggested by " + kenai.providerLabel + ". It runs as you (no admin rights). Nothing happens unless you press A." }
                    Rectangle { width: parent.width; height: cmdText.implicitHeight + 40; radius: 14; color: "#0B0908"; border.color: win.line
                        Text { id: cmdText; x: 24; y: 20; width: parent.width - 48; wrapMode: Text.WrapAnywhere
                            text: kenai.pendingCommand; color: win.hot; font.family: "monospace"; font.pixelSize: 26 } }
                    Row { spacing: 24
                        Rectangle { width: 240; height: 80; radius: 16; color: win.ember; border.color: win.hot; border.width: 3
                            Row { anchors.centerIn: parent; spacing: 14
                                Rectangle { width: 38; height: 38; radius: 19; color: "#fff"
                                    Text { anchors.centerIn: parent; text: "A"; color: win.ember; font.pixelSize: 19; font.weight: Font.Bold } }
                                Text { text: "Run it"; color: "#fff"; font.pixelSize: 26; font.weight: Font.DemiBold; anchors.verticalCenter: parent.verticalCenter } }
                            MouseArea { anchors.fill: parent; onClicked: kenai.approve() } }
                        Rectangle { width: 220; height: 80; radius: 16; color: "#2A201C"
                            Row { anchors.centerIn: parent; spacing: 14
                                Rectangle { width: 38; height: 38; radius: 19; color: win.ember
                                    Text { anchors.centerIn: parent; text: "B"; color: "#fff"; font.pixelSize: 19; font.weight: Font.Bold } }
                                Text { text: "Skip"; color: win.ink; font.pixelSize: 26; font.weight: Font.DemiBold; anchors.verticalCenter: parent.verticalCenter } }
                            MouseArea { anchors.fill: parent; onClicked: kenai.reject() } }
                    }
                }
            }
        }
    }
}
