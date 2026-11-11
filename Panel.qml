import QtQuick
import Quickshell
import qs.Commons
import qs.Ui

Panel {
  id: root
  moduleName: "tempest.gamemode"
  manageIpc: false

  property Item anchorItem: null
  property var hostWidget: null
  readonly property var barIdentity: hostWidget || root

  readonly property color foreground: bar ? bar.barForeground : Color.foreground
  readonly property string fontFamily: bar ? bar.fontFamily : Style.font.family

  readonly property bool gameModeActive: hostWidget && hostWidget.gameModeActive === true

  function truthy(value) {
    return value === true || value === 1 || value === "true" || value === "1"
  }

  readonly property bool lockKeys: {
    var value = setting("lockKeys", true)
    if (value === undefined || value === null || value === "") return true
    return truthy(value)
  }

  function open() {
    root.controller.show()
    if (hostWidget && hostWidget.refresh) hostWidget.refresh()
  }

  function close() {
    root.controller.hide()
  }

  function toggle() {
    if (root.opened) root.close()
    else root.open()
  }

  function switchPanel(direction) {
    if (root.bar && typeof root.bar.switchPanelFrom === "function")
      return root.bar.switchPanelFrom(root.barIdentity, direction)
    return false
  }

  function persistSettings(values) {
    var entry = { id: root.moduleName }
    for (var existing in root.settings) if (existing !== "id") entry[existing] = root.settings[existing]
    for (var key in values) entry[key] = values[key]

    root.settings = entry
    if (root.hostWidget && "settings" in root.hostWidget) root.hostWidget.settings = entry
    if (root.bar && root.bar.shell && typeof root.bar.shell.updateEntryInline === "function")
      root.bar.shell.updateEntryInline(root.moduleName, entry)
  }

  function setLockKeys(on) {
    persistSettings({ lockKeys: !!on })
    if (root.gameModeActive && hostWidget && hostWidget.applyLockKeys)
      hostWidget.applyLockKeys(on)
  }

  function setGameMode(on) {
    if (hostWidget && hostWidget.setGameMode) hostWidget.setGameMode(on)
    if (on) root.close()
  }

  onOpenedChanged: if (opened) popoutBar.refreshTargets()

  // The plugin bar only lists this chip's button. KeyboardPanel forwards a
  // bar click through bar.clickTargets, so a click on Network or Bluetooth
  // closed this popup and never reached that icon. Stock panels receive
  // every icon. This object is that list for this screen. Open and close
  // still go through the plugin bar. A click on this chip still toggles it.
  QtObject {
    id: popoutBar

    property string position: root.bar ? root.bar.position : "top"
    property int barSize: root.bar ? root.bar.barSize : 0
    property var activePopout: root.bar ? root.bar.activePopout : null
    property var clickTargets: []

    function requestPopout(owner) {
      if (root.bar) root.bar.requestPopout(owner)
    }

    function releasePopout(owner) {
      if (root.bar) root.bar.releasePopout(owner)
    }

    function barSizeFor(screenName) {
      if (root.bar && typeof root.bar.barSizeFor === "function") return root.bar.barSizeFor(screenName)
      return barSize
    }

    // KeyboardPanel asks the bar where the open card is, so a switch morphs
    // from that card. The plugin facade has both calls. This stand-in has
    // to forward them or the next card grows in on its own.
    function notePopoutCard(card) {
      if (root.bar && typeof root.bar.notePopoutCard === "function") root.bar.notePopoutCard(card)
    }

    function popoutCardFor(owner) {
      if (root.bar && typeof root.bar.popoutCardFor === "function") return root.bar.popoutCardFor(owner)
      return null
    }

    // A button on another screen is not a click on this one. A target
    // with no window still counts, matching the shell's own filter.
    function targetBelongsToWindow(target, window) {
      if (!target || !window) return false
      var attached = target.QsWindow
      if (!attached || !attached.window) return true
      return attached.window === window
    }

    function collect(item, out, seen) {
      if (!item || typeof item !== "object") return
      var n
      for (n = 0; n < seen.length; n++) if (seen[n] === item) return
      seen.push(item)
      if (typeof item.triggerPress === "function" && item.registeredBar) out.push(item)
      var kids = item.children
      var i
      if (kids) for (i = 0; i < kids.length; i++) collect(kids[i], out, seen)
      var loaded = item.item
      if (loaded && loaded !== item) collect(loaded, out, seen)
    }

    function refreshTargets() {
      // QsWindow is an attached type from the Quickshell module. This file
      // has to import that module or the walk below sees no window and every
      // bar click only closes this chip.
      var anchor = root.anchorItem
      var attached = anchor ? anchor.QsWindow : null
      var win = attached ? attached.window : null
      var out = []
      if (win && win.contentItem) collect(win.contentItem, out, [])
      var cur = clickTargets || []
      if (cur.length === out.length) {
        var same = true
        var i
        for (i = 0; i < out.length; i++) if (cur[i] !== out[i]) { same = false; break }
        if (same) return
      }
      clickTargets = out
    }
  }

  Timer {
    interval: 400
    repeat: true
    running: root.opened
    triggeredOnStart: true
    onTriggered: popoutBar.refreshTargets()
  }

  KeyboardPanel {
    id: panel
    anchorItem: root.anchorItem
    owner: root.hostWidget || root
    bar: popoutBar
    open: root.opened
    focusTarget: keyCatcher
    contentWidth: panel.fittedContentWidth(Style.space(480))
    contentHeight: panel.fittedContentHeight(content.implicitHeight)

    PanelKeyCatcher {
      id: keyCatcher
      anchors.fill: parent
      onCloseRequested: root.close()
      onTabRequested: function(direction) { root.switchPanel(direction) }

      Column {
        id: content
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.top: parent.top
        spacing: Style.space(14)

        PanelHero {
          width: parent.width
          title: "Game Mode"
          meta: root.gameModeActive ? "Optimized for play" : "Clean gaming session"
          foreground: root.foreground
          fontFamily: root.fontFamily
          iconOpacity: root.gameModeActive ? 1.0 : 0.7
          iconComponent: Component {
            Text {
              textFormat: Text.PlainText
              // nf-md-microsoft_xbox_controller / _off
              text: root.gameModeActive ? "󰖺" : "󰖻"
              color: root.gameModeActive ? Color.accent : root.foreground
              font.pixelSize: Style.font.display
              font.family: root.fontFamily
            }
          }
          trailingControl: Component {
            ToggleSwitch {
              checked: root.gameModeActive
              foreground: root.foreground
              accent: Color.accent
              onToggled: {
                if (root.hostWidget && root.hostWidget.toggleGameMode) root.hostWidget.toggleGameMode()
                else root.setGameMode(!root.gameModeActive)
                if (!root.gameModeActive) root.close()
              }
            }
          }
        }

        PlayTime {
          width: parent.width
          foreground: root.foreground
          fontFamily: root.fontFamily
          accent: Color.accent
          opened: root.opened
          logPath: hostWidget && hostWidget.stateDir ? hostWidget.stateDir + "/playtime.json" : ""
        }

        PanelSeparator { foreground: root.foreground }

        Column {
          width: parent.width
          spacing: Style.space(10)

          PanelSectionHeader {
            text: "SESSION"
            foreground: root.foreground
            fontFamily: root.fontFamily
          }

          Toggle {
            width: parent.width
            label: "Lock system keys"
            description: "Block Super shortcuts and Alt+Tab so they don't pull you out of the game. Workspaces 1–10, copy/paste/cut, and Super+M stay available. Super+Alt+G leaves Game Mode."
            checked: root.lockKeys
            foreground: root.foreground
            accent: Color.accent
            fontFamily: root.fontFamily
            onClicked: root.setLockKeys(!root.lockKeys)
          }

          Row {
            width: parent.width
            spacing: Style.space(20)

            Column {
              width: (parent.width - parent.spacing) / 2
              spacing: Style.spacing.labelGap
              InfoPair { label: "Notifications"; value: "Silent" }
              InfoPair { label: "Sleep"; value: "Stay awake" }
              InfoPair { label: "Night light"; value: "Off" }
            }

            Column {
              width: (parent.width - parent.spacing) / 2
              spacing: Style.spacing.labelGap
              InfoPair { label: "Power"; value: "Performance" }
              InfoPair { label: "Animations"; value: "Off" }
              InfoPair { label: "Gaps"; value: "Off" }
            }
          }
        }
      }
    }
  }

  component InfoPair: Row {
    property string label: ""
    property string value: ""

    width: parent.width
    spacing: Style.space(8)

    Text {
      textFormat: Text.PlainText
      text: label
      color: root.foreground
      opacity: 0.6
      font.family: root.fontFamily
      font.pixelSize: Style.font.bodySmall
    }

    Item {
      width: Math.max(0, parent.width - parent.children[0].implicitWidth - parent.children[2].implicitWidth - parent.spacing * 2)
      height: 1
    }

    Text {
      textFormat: Text.PlainText
      text: value
      color: root.foreground
      font.family: root.fontFamily
      font.pixelSize: Style.font.bodySmall
    }
  }
}
