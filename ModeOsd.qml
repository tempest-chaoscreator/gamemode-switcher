import QtQuick
import Quickshell
import Quickshell.Wayland
import qs.Commons
import qs.Commons as Commons
import qs.Ui

// Same card as omarchy.osd (bottom center, Style.space(67) off the edge).
// Do-not-disturb is already on when Game Mode starts, so a notification never
// draws. This overlay is not a notification.
Item {
  id: root

  property bool opened: false
  property bool active: false

  // nf-md-microsoft_xbox_controller U+F05BA, nf-md-microsoft_xbox_controller_off U+F05BB
  readonly property string iconOn: "󰖺"
  readonly property string iconOff: "󰖻"
  readonly property string icon: root.active ? root.iconOn : root.iconOff
  readonly property string message: root.active ? "Game Mode on" : "Game Mode off"
  readonly property color iconColor: root.active ? Commons.Color.accent : Commons.Color.popups.text

  readonly property int pad: Style.space(16)
  readonly property int gap: Style.space(16)
  readonly property int messageGap: Math.round(root.gap * 2 / 3)
  readonly property int maxMessageWidth: Style.space(190)
  // "off" is wider than "on", and the two glyphs differ. Pin both so the card
  // stays one size when the mode flips.
  readonly property int iconInkWidth: Math.ceil(Math.max(iconOnMetrics.tightBoundingRect.width, iconOffMetrics.tightBoundingRect.width))
  readonly property int messageWidth: Math.min(Math.ceil(Math.max(messageOnMetrics.advanceWidth, messageOffMetrics.advanceWidth)), root.maxMessageWidth)
  readonly property int contentWidth: root.iconInkWidth + root.messageGap + root.messageWidth

  function show(on) {
    root.active = on === true
    root.opened = true
    hideTimer.restart()
  }

  function close() {
    root.opened = false
  }

  Timer {
    id: hideTimer
    interval: 1200
    onTriggered: root.opened = false
  }

  TextMetrics {
    id: messageMetrics
    font.family: Style.font.family
    font.bold: true
    font.pixelSize: Style.font.title
    text: root.message
  }

  TextMetrics {
    id: messageOnMetrics
    font: messageMetrics.font
    text: "Game Mode on"
  }

  TextMetrics {
    id: messageOffMetrics
    font: messageMetrics.font
    text: "Game Mode off"
  }

  TextMetrics {
    id: iconMetrics
    font.family: Style.font.family
    font.pixelSize: Style.font.displayLarge
    text: root.icon
  }

  TextMetrics {
    id: iconOnMetrics
    font: iconMetrics.font
    text: root.iconOn
  }

  TextMetrics {
    id: iconOffMetrics
    font: iconMetrics.font
    text: root.iconOff
  }

  OverlayWindow {
    id: panel
    shown: root.opened
    shownKeyboardFocus: WlrKeyboardFocus.None
    WlrLayershell.namespace: "tempest-gamemode-osd"
    mask: Region {}

    BorderSurface {
      id: card
      width: card.borderLeft + root.pad + root.contentWidth + root.pad + card.borderRight
      height: card.borderTop + root.pad + Style.font.displayLarge + root.pad + card.borderBottom
      anchors.horizontalCenter: parent.horizontalCenter
      anchors.bottom: parent.bottom
      anchors.bottomMargin: Style.space(67)
      color: Util.alpha(Commons.Color.background, 0.97)
      borderSpec: Border.surfaceSpec("popups", "border", Commons.Color.popups.border, Math.max(1, Style.space(2)))
      radius: Style.cornerRadius
      opacity: root.opened ? 1 : 0

      Row {
        anchors.fill: parent
        anchors.topMargin: card.borderTop + root.pad
        anchors.rightMargin: card.borderRight + root.pad
        anchors.bottomMargin: card.borderBottom + root.pad
        anchors.leftMargin: card.borderLeft + root.pad
        spacing: root.messageGap

        Item {
          width: root.iconInkWidth
          height: parent.height

          Text {
            textFormat: Text.PlainText
            x: Math.round(-iconMetrics.tightBoundingRect.x)
            anchors.verticalCenter: parent.verticalCenter
            text: root.icon
            font: iconMetrics.font
            color: root.iconColor
          }
        }

        Text {
          textFormat: Text.PlainText
          width: root.messageWidth
          anchors.verticalCenter: parent.verticalCenter
          text: root.message
          font: messageMetrics.font
          color: Commons.Color.popups.text
          elide: Text.ElideRight
          maximumLineCount: 1
        }
      }
    }
  }
}
