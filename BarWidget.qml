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
  readonly property string stateDir: Quickshell.env("HOME") + "/.local/state/omarchy/gamemode"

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

  // nf-md-microsoft_xbox_controller U+F05BA, nf-md-microsoft_xbox_controller_off U+F05BB
  readonly property string iconOn: "󰖺"
  readonly property string iconOff: "󰖻"
  readonly property string icon: root.gameModeActive ? root.iconOn : root.iconOff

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
  readonly property bool ownsFocusedScreen: {
    var window = root.QsWindow.window
    var screen = window ? window.screen : null
    var monitor = screen ? Hyprland.monitorFor(screen) : null
    var focused = Hyprland.focusedMonitor
    if (monitor && focused && monitor.name && focused.name)
      return monitor.name === focused.name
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

  function ingestStatus(line) {
    var raw = String(line || "").trim()
    if (!raw) return
    try {
      var parsed = JSON.parse(raw)
      var next = parsed.active === true
      if (root.osdArmed && next !== root.gameModeActive)
        root.showModeOsd(next)
      root.gameModeActive = next
      root.osdArmed = true
    } catch (e) {}
  }

  function refresh() {
    statusProbe.running = false
    statusProbe.running = true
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

  Process {
    id: statusProbe
    running: true
    command: ["bash", root.helperPath, "status"]
    stdout: SplitParser {
      onRead: function(line) { root.ingestStatus(line) }
    }
  }

  FileView {
    path: root.stateDir
    watchChanges: true
    printErrors: false
    onFileChanged: root.refresh()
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

    function open(): void { root.open() }
    function close(): void { root.close() }
    function show(): void { root.open() }
    function hide(): void { root.close() }
    function toggle(): void { root.toggle() }
    function enter(): void { root.enterGameMode() }
    function exit(): void { root.exitGameMode() }
    function toggleMode(): void { root.toggleGameMode() }
  }

  BarIconButton {
    id: button
    anchors.fill: parent
    bar: root.bar
    text: root.icon
    active: root.gameModeActive
    activeColor: Color.accent
    tooltipText: root.gameModeActive
      ? "Click to open — right-click to leave Game Mode"
      : "Click to open — right-click to enter Game Mode"
    onPressed: function(b) {
      if (b === Qt.RightButton) {
        root.toggleGameMode()
        root.close()
        return
      }
      root.toggle()
    }
  }
}
