import QtQuick
import Quickshell
import Quickshell.Hyprland
import Quickshell.Io
import qs.Commons
import qs.Ui
import "OsdGate.js" as OsdGate

BarWidget {
  id: root
  moduleName: "tempest.gamemode"

  readonly property string helperPath: Qt.resolvedUrl("gamemode.sh").toString().replace(/^file:\/\//, "")
  // Same directory as gamemode.sh and gamemode-submap.lua. The script-only
  // GAMEMODE_STATE_DIR override is for tests and is not read here.
  readonly property string stateDir: (Quickshell.env("XDG_STATE_HOME") || (Quickshell.env("HOME") + "/.local/state")) + "/omarchy/gamemode"

  function truthy(value) {
    return value === true || value === 1 || value === "true" || value === "1"
  }

  readonly property bool lockKeys: {
    var value = setting("lockKeys", true)
    if (value === undefined || value === null || value === "") return true
    return truthy(value)
  }

  property bool gameModeActive: false
  property bool osdArmed: false

  // nf-md-gamepad_variant U+F0297, nf-md-gamepad_variant_outline U+F0EB7
  readonly property string iconOn: "\uDB80\uDE97"
  readonly property string iconOff: "\uDB83\uDEB7"
  readonly property string icon: root.gameModeActive ? root.iconOn : root.iconOff

  // The bar fits a glyph's long side into iconSize. This mark is wider than
  // it is tall, so that fit leaves it short of the icons beside it. Both
  // states are drawn one pixel past iconSize: the scaled outline lands a
  // pixel short of its tight box, and that extra pixel puts the ink on the
  // same rows as the icons beside it. The slot keeps the same side pad as a
  // square icon, using the wider of the two.
  readonly property real glyphInk: Style.bar.iconSize + 1
  readonly property real glyphPaintedWidth: root.glyphInk * Math.max(
    iconOnInk.tightBoundingRect.width / Math.max(1, iconOnInk.tightBoundingRect.height),
    iconOffInk.tightBoundingRect.width / Math.max(1, iconOffInk.tightBoundingRect.height))
  readonly property real glyphPad: Math.max(0, (Style.bar.iconSlot - Style.bar.iconSize) / 2)
  readonly property real glyphSlot: Math.max(Style.bar.iconSlot, Math.ceil(glyphPaintedWidth + glyphPad * 2))

  readonly property bool opened: panelLoader.item ? panelLoader.item.opened === true : false
  readonly property bool popoutSwitchClosing: panelLoader.item ? panelLoader.item.popoutSwitchClosing === true : false

  function open() {
    if (panelLoader.item) panelLoader.item.open()
  }

  function close() {
    if (panelLoader.item) panelLoader.item.close()
  }

  function toggle() {
    if (panelLoader.item) panelLoader.item.toggle()
  }

  // One IpcHandler target is claimed by a single widget. A shell call such
  // as `show` would open the chip on whichever monitor registered first.
  // Clicks stay on this widget: the icon under the pointer is the one to open.
  function uiWidget() {
    if (root.ownsFocusedScreen) return root
    var items = root.bar && typeof root.bar.moduleWidgets === "function"
      ? root.bar.moduleWidgets(root.moduleName) : null
    if (!items) return root
    var i
    for (i = 0; i < items.length; i++) {
      var item = items[i]
      if (item && item !== root && item.ownsFocusedScreen) return item
    }
    return root
  }

  function openOnFocusedScreen() { root.uiWidget().open() }
  function closeOnFocusedScreen() { root.uiWidget().close() }
  function toggleOnFocusedScreen() { root.uiWidget().toggle() }

  function closeForPopoutSwitch() {
    if (panelLoader.item) panelLoader.item.closeForPopoutSwitch()
  }

  function injectPanel() {
    var target = panelLoader.item
    if (!target) return
    if ("bar" in target) target.bar = root.bar
    if ("settings" in target) target.settings = root.settings
    if ("anchorItem" in target) target.anchorItem = button
    if ("hostWidget" in target) target.hostWidget = root
  }

  // One widget is created per monitor, and each one sees the state change.
  // The alert and the play-time watcher belong on the screen being looked at.
  // A widget that cannot name its monitor stays quiet while another one can,
  // so two screens do not both draw the alert.
  readonly property bool ownsFocusedScreen: {
    var window = root.QsWindow.window
    var screen = window ? window.screen : null
    var monitor = screen ? Hyprland.monitorFor(screen) : null
    var focused = Hyprland.focusedMonitor
    if (focused && focused.name) {
      if (!(monitor && monitor.name)) return false
      return monitor.name === focused.name
    }
    var items = root.bar && typeof root.bar.moduleWidgets === "function"
      ? root.bar.moduleWidgets(root.moduleName) : [root]
    return !items.length || items[0] === root
  }

  function ownsOsd() {
    return root.ownsFocusedScreen
  }

  function ensureWatch() {
    if (!root.gameModeActive || !root.ownsFocusedScreen) return
    Quickshell.execDetached(["bash", root.helperPath, "ensure-watch"])
  }

  function showModeOsd(on) {
    if (!root.ownsOsd()) return
    if (!OsdGate.take(on === true)) return
    if (osdLoader.item) osdLoader.item.show(on)
  }

  function ingestActive(on) {
    var next = on === true
    if (root.osdArmed && next !== root.gameModeActive)
      root.showModeOsd(next)
    root.gameModeActive = next
    root.osdArmed = true
  }

  function refresh() {
    activeFlag.reload()
  }

  // Enter and toggle both have to carry the key-lock setting. The script
  // otherwise locks keys on every enter, including right-click and Super+Alt+G.
  function launchMode(command) {
    var args = ["bash", root.helperPath, command]
    if (!root.lockKeys) args.push("--no-lock-keys")
    Quickshell.execDetached(args)
    Qt.callLater(root.refresh)
  }

  function enterGameMode() {
    launchMode("enter")
  }

  function exitGameMode() {
    Quickshell.execDetached(["bash", root.helperPath, "exit"])
    Qt.callLater(root.refresh)
  }

  function setGameMode(on) {
    if (on) root.enterGameMode()
    else root.exitGameMode()
  }

  // The script decides on or off while it holds the lock. A second press
  // waits, then flips the other way, instead of repeating the first one.
  function toggleGameMode() {
    launchMode("toggle")
  }

  function applyLockKeys(on) {
    Quickshell.execDetached(["bash", root.helperPath, "keys", on ? "on" : "off"])
    Qt.callLater(root.refresh)
  }

  implicitWidth: button.implicitWidth
  implicitHeight: button.implicitHeight

  onBarChanged: injectPanel()
  onSettingsChanged: injectPanel()

  Timer {
    interval: 60000
    repeat: true
    running: root.gameModeActive && root.ownsFocusedScreen
    triggeredOnStart: true
    onTriggered: root.ensureWatch()
  }

  // The flag file is the whole on/off state. Reading it skips a shell and a
  // hyprctl round trip. The directory watch exists so creating or deleting
  // the flag is seen even when the file itself was not there to watch.
  FileView {
    id: activeFlag
    path: root.stateDir + "/active"
    watchChanges: true
    printErrors: false
    onLoaded: root.ingestActive(true)
    onLoadFailed: root.ingestActive(false)
    onFileChanged: reload()
  }

  FileView {
    path: root.stateDir
    watchChanges: true
    printErrors: false
    onFileChanged: activeFlag.reload()
  }

  Loader {
    id: panelLoader
    active: true
    source: Qt.resolvedUrl("Panel.qml")
    visible: false
    onLoaded: {
      root.injectPanel()
      Qt.callLater(root.injectPanel)
    }
  }

  Loader {
    id: osdLoader
    active: true
    source: Qt.resolvedUrl("ModeOsd.qml")
  }

  IpcHandler {
    target: "tempest.gamemode"

    function open(): void { root.openOnFocusedScreen() }
    function close(): void { root.closeOnFocusedScreen() }
    function show(): void { root.openOnFocusedScreen() }
    function hide(): void { root.closeOnFocusedScreen() }
    function toggle(): void { root.toggleOnFocusedScreen() }
    function enter(): void { root.enterGameMode() }
    function exit(): void { root.exitGameMode() }
    function toggleMode(): void { root.toggleGameMode() }
  }

  TextMetrics {
    id: iconOnInk
    font.family: button.fontFamily
    font.pixelSize: Style.bar.iconFont * 100
    text: root.iconOn
  }

  TextMetrics {
    id: iconOffInk
    font.family: button.fontFamily
    font.pixelSize: Style.bar.iconFont * 100
    text: root.iconOff
  }

  // An empty component keeps the button in the bar. The mark is drawn beside
  // it, height-fitted, because the button's own glyph would shrink the long side.
  Component {
    id: glyphShell
    Item {}
  }

  BarIconButton {
    id: button
    anchors.fill: parent
    bar: root.bar
    text: ""
    iconComponent: glyphShell
    slotSize: root.bar && root.bar.vertical ? Style.bar.iconSlot : root.glyphSlot
    active: root.gameModeActive
    activeColor: Color.accent
    tooltipText: (root.opened ? "Click to close" : "Click to open")
      + (root.gameModeActive
        ? " — right-click to leave Game Mode"
        : " — right-click to enter Game Mode")
    onPressed: function(b) {
      if (b === Qt.RightButton) {
        root.toggleGameMode()
        root.close()
        return
      }
      root.toggle()
    }
  }

  Item {
    // Drawn one pixel below center. The scaled outline otherwise sits
    // one pixel above the square icons beside it.
    x: button.x + (button.width - width) / 2
    y: button.y + (button.height - height) / 2 + 1
    width: face.box
    height: face.box
    scale: button.pressScale

    OpticalGlyph {
      id: face
      // Long side of the ink once it is glyphInk tall. The glyph scales to
      // that, so the height matches the icons beside it.
      readonly property real box: root.glyphInk * Math.max(tightWidth, tightHeight) / Math.max(1, tightHeight)
      width: box
      height: box
      text: root.icon
      fontFamily: button.fontFamily
      fontSize: Style.bar.iconFont
      paintedSize: box
      color: root.gameModeActive ? Color.accent : button.foreground

      Behavior on color {
        ColorAnimation { duration: Style.duration(160) }
      }
    }
  }
}
