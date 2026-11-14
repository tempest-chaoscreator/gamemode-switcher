import QtQuick
import Quickshell
import Quickshell.Io
import qs.Commons
import qs.Ui
import "PlayLog.js" as PlayLog

// One fixed slot for Day, Week, and Total. Empty logs keep the same height
// so the chip does not jump while the arrows move through the log.
Item {
  id: root

  property color foreground: Color.foreground
  property color accent: Color.accent
  property string fontFamily: Style.font.family
  property string logPath: ""
  property bool opened: false

  readonly property int controlH: Style.spacing.controlHeight
  readonly property int summaryH: Style.space(22)
  readonly property int bodyH: Style.space(176)
  readonly property int blockGap: Style.space(8)
  readonly property int slotH: controlH + blockGap + summaryH + blockGap + bodyH
  readonly property int letterH: Style.space(16)
  readonly property int rowH: Style.space(28)
  readonly property int heatGap: Style.space(3)
  readonly property int heatLabelW: Style.space(32)
  property var gamePalette: ({})
  readonly property int monthLabelH: Style.space(16)
  readonly property int legendH: Style.space(16)
  readonly property int pageButtonW: Style.space(68)

  implicitHeight: slotH
  height: slotH
  clip: true

  property string page: "week"
  property var log: PlayLog.emptyLog()
  property string dayKey: ""
  property string weekEndKey: ""
  property string heatMonthKey: ""
  property var weekKeys: []
  // One scan of the log per change. Each bar and ring slice reads these
  // instead of walking the log again.
  readonly property string playLeader: PlayLog.mostPlayed(log)
  readonly property int weekMaxSeconds: {
    var maxSeconds = 0
    var i
    for (i = 0; i < weekKeys.length; i++)
      maxSeconds = Math.max(maxSeconds, PlayLog.dayTotal(log, weekKeys[i]))
    return maxSeconds
  }
  property var heatCols: []
  property var dayGames: []
  property string selectedName: ""
  property string previewName: ""
  property int hoverWeek: -1
  property string hoverKey: ""
  property date now: new Date()

  readonly property string todayKey: PlayLog.ymd(now)
  readonly property string earliestKey: PlayLog.earliestKey(log)
  readonly property string hoverLine: {
    if (page === "week" && hoverWeek >= 0 && hoverWeek < weekKeys.length)
      return PlayLog.dayHover(log, weekKeys[hoverWeek])
    if (page === "total" && hoverKey !== "")
      return PlayLog.dayHover(log, hoverKey)
    return ""
  }
  readonly property string summaryLeftText: {
    if (page === "day") {
      if (!dayKey) return ""
      var heading = PlayLog.dayHeading(dayKey)
      return dayKey === todayKey ? heading + " · Today" : heading
    }
    if (page === "total") return heatMonthKey ? PlayLog.heatRangeLabel(heatMonthKey, PlayLog.heatMonthCount()) : ""
    return weekEndKey ? PlayLog.weekLabel(weekEndKey, todayKey) : ""
  }
  readonly property string summaryRightText: {
    if (page === "day") {
      var duration = PlayLog.formatDuration(PlayLog.dayTotal(log, dayKey))
      return selectedName !== "" ? duration + " · " + selectedName : duration
    }
    if (page === "total") return PlayLog.rangeSummary(log, PlayLog.heatKeys(heatCols, todayKey))
    return PlayLog.rangeSummary(log, weekKeys)
  }
  readonly property bool canBack: {
    if (earliestKey === "") return false
    if (page === "day") return dayKey > earliestKey
    if (page === "week") return weekKeys.length > 0 && weekKeys[0] > earliestKey
    return heatMonthKey !== "" && earliestKey < heatMonthKey
  }
  readonly property bool canForward: {
    if (page === "day") return dayKey !== "" && dayKey < todayKey
    if (page === "week") return weekEndKey !== "" && weekEndKey < todayKey
    if (heatMonthKey === "" || todayKey === "") return false
    var latestStart = PlayLog.addMonthsKey(todayKey.substring(0, 8) + "01", 1 - PlayLog.heatMonthCount())
    return heatMonthKey < latestStart
  }
  readonly property int heatCell: {
    var cols = Math.max(1, heatCols.length)
    var gaps = Math.max(0, cols - 1)
    var gridW = Math.max(1, width - heatLabelW - Style.space(8))
    var byW = Math.floor((gridW - gaps * heatGap) / cols)
    var gridH = bodyH - monthLabelH - legendH - Style.space(12)
    var byH = Math.floor((gridH - 6 * heatGap) / 7)
    return Math.max(6, Math.min(byW, byH))
  }

  function boot() {
    var key = PlayLog.ymd(new Date())
    now = new Date()
    dayKey = key
    weekEndKey = key
    weekKeys = PlayLog.weekKeys(key)
    heatMonthKey = PlayLog.addMonthsKey(key.substring(0, 8) + "01", 1 - PlayLog.heatMonthCount())
    heatCols = PlayLog.heatColumns(heatMonthKey, PlayLog.heatMonthCount())
    hoverWeek = -1
    hoverKey = ""
    previewName = ""
    page = "week"
    refreshDay()
  }

  function applyLog(text) {
    log = PlayLog.parseLog(text)
  }

  function refreshDay() {
    var games = PlayLog.gamesOn(log, dayKey)
    dayGames = games
    var keep = false
    var previewOk = false
    var i
    for (i = 0; i < games.length; i++) {
      if (games[i].name === selectedName) keep = true
      if (games[i].name === previewName) previewOk = true
    }
    if (!keep) selectedName = games.length ? games[0].name : ""
    // A log save used to clear the row under the pointer once a minute.
    if (!previewOk) previewName = ""
  }

  function openDay(key) {
    if (!key) return
    hoverWeek = -1
    hoverKey = ""
    previewName = ""
    dayKey = key
    page = "day"
  }

  function selectPage(next) {
    if (next === page) return
    if (next === "week") {
      weekEndKey = PlayLog.weekEndFor(dayKey || todayKey, todayKey)
      weekKeys = PlayLog.weekKeys(weekEndKey)
    } else if (next === "total") {
      heatMonthKey = PlayLog.heatStartFor(dayKey || todayKey, todayKey)
      heatCols = PlayLog.heatColumns(heatMonthKey, PlayLog.heatMonthCount())
    }
    hoverWeek = -1
    hoverKey = ""
    previewName = ""
    page = next
  }

  function step(direction) {
    if (direction < 0 && !canBack) return
    if (direction > 0 && !canForward) return
    if (page === "day") {
      dayKey = PlayLog.addDaysKey(dayKey, direction)
    } else if (page === "week") {
      weekEndKey = PlayLog.addDaysKey(weekEndKey, direction * 7)
      weekKeys = PlayLog.weekKeys(weekEndKey)
    } else {
      heatMonthKey = PlayLog.addMonthsKey(heatMonthKey, direction)
      heatCols = PlayLog.heatColumns(heatMonthKey, PlayLog.heatMonthCount())
    }
    hoverWeek = -1
    hoverKey = ""
    previewName = ""
  }

  function barHeight(index, plotHeight) {
    if (index < 0 || index >= weekKeys.length) return 0
    var seconds = PlayLog.dayTotal(log, weekKeys[index])
    if (seconds <= 0 || weekMaxSeconds <= 0) return 0
    return Math.round(Math.max(2, seconds / weekMaxSeconds * plotHeight))
  }

  function applyPalette(text) {
    gamePalette = PlayLog.parsePalette(text || "", accent)
  }

  // The most-played game uses the theme accent. Every other game keeps one
  // palette role, and both charts paint that role's hex with nothing mixed in.
  function gameColor(name) {
    return PlayLog.colorFor(name, gamePalette, playLeader)
  }

  function columnOffset(index) {
    return index * (heatCell + heatGap)
  }

  // Largest game sits on the bottom of the column. Heights share the same
  // scale as the full day bar, and the colors match the day ring.
  // Heights sum to the bar. Rounding used to make the stack taller than
  // the bar, and the clip then cut off the largest game at the bottom.
  function barSegments(index, plotHeight) {
    var full = barHeight(index, plotHeight)
    if (full <= 0) return []
    var games = PlayLog.gamesOn(log, weekKeys[index])
    var count = games.length
    if (!count) return []
    var total = 0
    var i
    for (i = 0; i < count; i++) total += games[i].seconds
    if (total <= 0) return []
    var gap = count > 1 ? 1 : 0
    var usable = full - gap * (count - 1)
    if (usable < count) {
      gap = 0
      usable = full
    }
    if (count > usable) {
      games = games.slice(0, usable)
      count = games.length
      total = 0
      for (i = 0; i < count; i++) total += games[i].seconds
      if (total <= 0) return []
      gap = 0
      usable = full
    }
    var heights = []
    var assigned = 0
    for (i = 0; i < count; i++) {
      var remain = count - i - 1
      var piece = i === count - 1 ? usable - assigned : Math.round(usable * games[i].seconds / total)
      if (piece < 1) piece = 1
      var maxPiece = usable - assigned - remain
      if (piece > maxPiece) piece = maxPiece
      heights.push(piece)
      assigned += piece
    }
    var out = []
    var y = 0
    for (i = count - 1; i >= 0; i--) {
      out.push({
        name: games[i].name,
        y: y,
        height: heights[i],
        color: gameColor(games[i].name)
      })
      y += heights[i] + gap
    }
    return out
  }

  function levelColor(level) {
    if (level <= 0) return Qt.rgba(foreground.r, foreground.g, foreground.b, 0.08)
    if (level >= 5) return accent
    var alphas = [0, 0.24, 0.42, 0.6, 0.8]
    return Qt.rgba(foreground.r, foreground.g, foreground.b, alphas[level])
  }

  function heatFill(day) {
    // Out of this month. Dimmer than a day that simply has no play.
    if (!day || !day.inRange)
      return Qt.rgba(foreground.r, foreground.g, foreground.b, 0.04)
    // Still this month. A day that has not happened is not clickable, and it
    // uses the empty-day color so the month stays one block.
    if (day.ymd && day.ymd > todayKey)
      return levelColor(0)
    return levelColor(PlayLog.bucket(PlayLog.dayTotal(log, day.ymd)))
  }

  function legendFill(level) {
    return levelColor(level)
  }

  Component.onCompleted: {
    // colors.toml may still be loading. Use the live accent until it arrives,
    // and do not wipe a palette that already loaded.
    if (!gamePalette.accent) applyPalette(paletteText)
    boot()
  }
  onDayKeyChanged: refreshDay()
  onLogChanged: refreshDay()
  onAccentChanged: applyPalette(paletteText)
  onOpenedChanged: if (opened) {
    boot()
    logFile.reload()
    paletteFile.reload()
  }

  Timer {
    interval: 30000
    repeat: true
    running: root.opened
    triggeredOnStart: true
    onTriggered: root.now = new Date()
  }

  property string paletteText: ""

  FileView {
    id: paletteFile
    path: Color.currentThemePath + "/colors.toml"
    watchChanges: true
    printErrors: false
    onLoaded: {
      root.paletteText = text()
      root.applyPalette(root.paletteText)
    }
    onLoadFailed: root.applyPalette("")
    onFileChanged: reload()
  }

  FileView {
    id: logFile
    path: root.logPath
    watchChanges: true
    atomicWrites: true
    printErrors: false
    onLoaded: root.applyLog(text())
    onLoadFailed: root.applyLog("")
    // The watcher rewrites the log about once a minute. Parsing it while the
    // chip is closed rebuilds every chart for a panel nobody is looking at.
    onFileChanged: if (root.opened) reload()
  }

  component SquareButton: Button {
    property bool dimmed: false

    radius: 0
    bordered: true
    height: root.controlH
    fontFamily: root.fontFamily
    fontSize: Style.font.bodySmall
    foreground: root.foreground
    accent: root.accent
    verticalPadding: 0
    horizontalPadding: Style.space(6)
    opacity: dimmed ? 0.35 : 1
  }

  Row {
    id: controls
    width: parent.width
    height: root.controlH
    spacing: Style.space(4)

    SquareButton {
      width: root.controlH
      text: "<"
      dimmed: !root.canBack
      enabled: root.canBack
      onClicked: root.step(-1)
    }

    SquareButton {
      width: root.controlH
      text: ">"
      dimmed: !root.canForward
      enabled: root.canForward
      onClicked: root.step(1)
    }

    Item {
      width: Math.max(0, controls.width - root.controlH * 2 - pageGroup.width - controls.spacing * 3)
      height: 1
    }

    Row {
      id: pageGroup
      height: root.controlH
      spacing: -Style.normalBorderWidth

      SquareButton {
        width: root.pageButtonW
        text: "Day"
        selected: root.page === "day"
        onClicked: root.selectPage("day")
      }
      SquareButton {
        width: root.pageButtonW
        text: "Week"
        selected: root.page === "week"
        onClicked: root.selectPage("week")
      }
      SquareButton {
        width: root.pageButtonW
        text: "Total"
        selected: root.page === "total"
        onClicked: root.selectPage("total")
      }
    }
  }

  Item {
    id: summary
    anchors.top: controls.bottom
    anchors.topMargin: root.blockGap
    width: parent.width
    height: root.summaryH

    Text {
      visible: root.hoverLine === ""
      anchors.left: parent.left
      anchors.verticalCenter: parent.verticalCenter
      width: Math.min(implicitWidth, parent.width * 0.48)
      textFormat: Text.PlainText
      text: root.summaryLeftText
      color: root.foreground
      font.family: root.fontFamily
      font.pixelSize: Style.font.bodySmall
      elide: Text.ElideRight
    }

    Text {
      id: summaryRight
      visible: root.hoverLine === ""
      anchors.right: parent.right
      anchors.verticalCenter: parent.verticalCenter
      width: Math.max(0, parent.width * 0.5)
      horizontalAlignment: Text.AlignRight
      textFormat: Text.PlainText
      text: root.summaryRightText
      color: root.foreground
      font.family: root.fontFamily
      font.pixelSize: Style.font.bodySmall
      elide: Text.ElideRight
    }

    Text {
      visible: root.hoverLine !== ""
      anchors.fill: parent
      verticalAlignment: Text.AlignVCenter
      textFormat: Text.PlainText
      text: root.hoverLine
      color: root.foreground
      font.family: root.fontFamily
      font.pixelSize: Style.font.bodySmall
      elide: Text.ElideRight
    }
  }

  Item {
    id: body
    anchors.top: summary.bottom
    anchors.topMargin: root.blockGap
    width: parent.width
    height: root.bodyH

    Item {
      anchors.fill: parent
      visible: root.page === "week"

      Item {
        id: plot
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.top: parent.top
        height: parent.height - root.letterH

        Row {
          anchors.fill: parent

          Repeater {
            model: root.weekKeys

            Item {
              property int dayIndex: index

              width: plot.width / Math.max(1, root.weekKeys.length)
              height: plot.height

              Rectangle {
                anchors.fill: parent
                color: root.foreground
                opacity: root.hoverWeek === dayIndex ? 0.08 : 0
              }

              Item {
                width: parent.width * 0.62
                height: root.barHeight(dayIndex, plot.height)
                anchors.bottom: parent.bottom
                anchors.horizontalCenter: parent.horizontalCenter
                clip: true

                Repeater {
                  model: root.barSegments(dayIndex, plot.height)

                  Rectangle {
                    y: modelData.y
                    width: parent.width
                    height: modelData.height
                    color: modelData.color
                  }
                }
              }

              MouseArea {
                anchors.fill: parent
                hoverEnabled: true
                onEntered: root.hoverWeek = dayIndex
                onExited: if (root.hoverWeek === dayIndex) root.hoverWeek = -1
                onClicked: root.openDay(modelData)
              }
            }
          }
        }
      }

      Row {
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.bottom: parent.bottom
        height: root.letterH

        Repeater {
          model: root.weekKeys

          Text {
            width: plot.width / Math.max(1, root.weekKeys.length)
            height: root.letterH
            textFormat: Text.PlainText
            text: PlayLog.weekdayLetter(modelData)
            color: modelData === root.todayKey ? root.accent : root.foreground
            opacity: modelData === root.todayKey ? 1 : 0.65
            font.family: root.fontFamily
            font.pixelSize: Style.font.caption
            horizontalAlignment: Text.AlignHCenter
            verticalAlignment: Text.AlignVCenter
          }
        }
      }
    }

    Item {
      anchors.fill: parent
      visible: root.page === "total"

      Item {
        id: monthRow
        x: root.heatLabelW
        y: 0
        width: parent.width - x
        height: root.monthLabelH
        clip: false

        // Labels sit on the column that contains the 1st, and paint wider than
        // that cell. A Row would keep each label inside its cell and turn the
        // name into a dash.
        Repeater {
          model: root.heatCols

          Text {
            x: root.columnOffset(index)
            height: monthRow.height
            visible: text !== ""
            textFormat: Text.PlainText
            text: modelData.label || ""
            color: root.foreground
            opacity: 0.65
            font.family: root.fontFamily
            font.pixelSize: Style.font.caption
            verticalAlignment: Text.AlignVCenter
          }
        }
      }

      Column {
        id: dayNames
        x: 0
        y: root.monthLabelH + Style.space(4)
        width: root.heatLabelW
        spacing: root.heatGap

        Repeater {
          model: ["Mon", "", "Wed", "", "Fri", "", ""]

          Text {
            width: dayNames.width
            height: root.heatCell
            textFormat: Text.PlainText
            text: modelData
            color: root.foreground
            opacity: 0.65
            font.family: root.fontFamily
            font.pixelSize: Style.font.caption
            verticalAlignment: Text.AlignVCenter
          }
        }
      }

      Column {
        id: heatGrid
        x: root.heatLabelW
        y: root.monthLabelH + Style.space(4)
        spacing: root.heatGap

        Repeater {
          model: 7

          Row {
            property int row: index
            spacing: root.heatGap
            height: root.heatCell

            Repeater {
              model: root.heatCols

              Rectangle {
                id: cell
                property var day: modelData && modelData.days ? modelData.days[parent.row] : null
                property bool future: !!(day && day.ymd && day.ymd > root.todayKey)
                property bool playable: !!(day && day.inRange && day.ymd && !future)
                property bool today: !!(day && day.ymd && day.ymd === root.todayKey)
                property int level: {
                  if (!(day && day.inRange && day.ymd) || future)
                    return 0
                  return PlayLog.bucket(PlayLog.dayTotal(root.log, day.ymd))
                }

                width: root.heatCell
                height: root.heatCell
                color: root.heatFill(day)
                border.width: cell.today || (playable && root.hoverKey === day.ymd) ? 1 : 0
                // A full day is filled with the accent, so an accent outline
                // would disappear. Use the foreground for that cell.
                border.color: cell.level >= 5 ? root.foreground : root.accent

                MouseArea {
                  anchors.fill: parent
                  enabled: cell.playable
                  hoverEnabled: true
                  onEntered: root.hoverKey = cell.day.ymd
                  onExited: if (root.hoverKey === cell.day.ymd) root.hoverKey = ""
                  onClicked: root.openDay(cell.day.ymd)
                }
              }
            }
          }
        }
      }

      Row {
        anchors.left: parent.left
        anchors.bottom: parent.bottom
        height: root.legendH
        spacing: Style.space(4)

        Text {
          textFormat: Text.PlainText
          text: "Less"
          color: root.foreground
          opacity: 0.65
          font.family: root.fontFamily
          font.pixelSize: Style.font.caption
          anchors.verticalCenter: parent.verticalCenter
        }

        Repeater {
          model: 6

          Rectangle {
            width: Style.space(10)
            height: Style.space(10)
            anchors.verticalCenter: parent.verticalCenter
            color: root.legendFill(index)
          }
        }

        Text {
          textFormat: Text.PlainText
          text: "More · over 6h"
          color: root.foreground
          opacity: 0.65
          font.family: root.fontFamily
          font.pixelSize: Style.font.caption
          anchors.verticalCenter: parent.verticalCenter
        }
      }
    }

    Item {
      anchors.fill: parent
      visible: root.page === "day"

      Item {
        id: donutBox
        width: Math.min(parent.height, Style.space(160))
        height: parent.height
        anchors.left: parent.left

        Canvas {
          id: donut
          anchors.centerIn: parent
          width: parent.width - Style.space(8)
          height: width
          antialiasing: true

          onWidthChanged: requestPaint()
          onHeightChanged: requestPaint()
          onPaint: {
            var ctx = getContext("2d")
            if (!ctx) return
            ctx.reset()
            var cx = width / 2
            var cy = height / 2
            var outer = Math.min(width, height) / 2 - 1
            var inner = outer * 0.62
            var mid = (outer + inner) / 2
            var thick = outer - inner
            var games = root.dayGames
            var i
            ctx.lineCap = "butt"
            if (!games.length) {
              ctx.beginPath()
              ctx.arc(cx, cy, mid, 0, Math.PI * 2)
              ctx.lineWidth = thick
              ctx.strokeStyle = Qt.rgba(root.foreground.r, root.foreground.g, root.foreground.b, 0.16)
              ctx.stroke()
              return
            }
            var total = 0
            for (i = 0; i < games.length; i++) total += games[i].seconds
            if (total <= 0) return
            var angle = -Math.PI / 2
            var gap = games.length > 1 ? 0.05 : 0
            var focusName = root.previewName !== "" ? root.previewName : root.selectedName
            for (i = 0; i < games.length; i++) {
              var sweep = games[i].seconds / total * Math.PI * 2
              var pad = sweep > gap ? gap / 2 : 0
              ctx.beginPath()
              ctx.arc(cx, cy, mid, angle + pad, angle + sweep - pad, false)
              ctx.lineWidth = thick
              ctx.strokeStyle = root.gameColor(games[i].name)
              ctx.globalAlpha = focusName === "" || games[i].name === focusName ? 1 : 0.28
              ctx.stroke()
              angle += sweep
            }
            ctx.globalAlpha = 1
          }

          Connections {
            target: root
            function onDayGamesChanged() { donut.requestPaint() }
            function onLogChanged() { donut.requestPaint() }
            function onForegroundChanged() { donut.requestPaint() }
            function onAccentChanged() { donut.requestPaint() }
            function onGamePaletteChanged() { donut.requestPaint() }
            function onPreviewNameChanged() { donut.requestPaint() }
            function onSelectedNameChanged() { donut.requestPaint() }
          }
        }

        Column {
          anchors.centerIn: parent
          width: donut.width * 0.46
          spacing: 0

          Text {
            width: parent.width
            visible: root.previewName !== "" || root.selectedName !== ""
            textFormat: Text.PlainText
            text: root.previewName !== "" ? root.previewName : root.selectedName
            color: root.foreground
            font.family: root.fontFamily
            font.pixelSize: Style.font.caption
            horizontalAlignment: Text.AlignHCenter
            elide: Text.ElideRight
          }

          Text {
            width: parent.width
            visible: root.previewName !== "" || root.selectedName !== ""
            textFormat: Text.PlainText
            text: {
              var name = root.previewName !== "" ? root.previewName : root.selectedName
              var i
              for (i = 0; i < root.dayGames.length; i++) {
                if (root.dayGames[i].name === name)
                  return PlayLog.formatDuration(root.dayGames[i].seconds)
              }
              return ""
            }
            color: root.foreground
            font.family: root.fontFamily
            font.pixelSize: Style.font.body
            horizontalAlignment: Text.AlignHCenter
            elide: Text.ElideRight
          }
        }
      }

      Item {
        anchors.left: donutBox.right
        anchors.leftMargin: Style.space(8)
        anchors.right: parent.right
        anchors.top: parent.top
        anchors.bottom: parent.bottom

        Flickable {
          id: listFlick
          anchors.fill: parent
          clip: true
          contentWidth: width
          contentHeight: Math.max(height, listCol.implicitHeight)
          boundsBehavior: Flickable.StopAtBounds
          flickableDirection: Flickable.VerticalFlick

          Column {
            id: listCol
            width: listFlick.width
            visible: root.dayGames.length > 0

            Repeater {
              model: root.dayGames

              Item {
                width: listCol.width
                height: root.rowH

                Rectangle {
                  anchors.fill: parent
                  color: (root.previewName === modelData.name
                    || (root.previewName === "" && root.selectedName === modelData.name))
                    ? Style.selectedFillFor(root.foreground, root.accent, Color.urgent)
                    : "transparent"
                }

                Rectangle {
                  id: swatch
                  anchors.left: parent.left
                  anchors.leftMargin: Style.space(6)
                  anchors.verticalCenter: parent.verticalCenter
                  width: Style.space(8)
                  height: Style.space(8)
                  radius: width / 2
                  color: root.gameColor(modelData.name)
                }

                Text {
                  id: gameTime
                  anchors.right: parent.right
                  anchors.rightMargin: Style.space(6)
                  anchors.verticalCenter: parent.verticalCenter
                  textFormat: Text.PlainText
                  text: PlayLog.formatDuration(modelData.seconds)
                  color: root.foreground
                  font.family: root.fontFamily
                  font.pixelSize: Style.font.bodySmall
                }

                Text {
                  anchors.left: swatch.right
                  anchors.leftMargin: Style.space(8)
                  anchors.right: gameTime.left
                  anchors.rightMargin: Style.space(8)
                  anchors.verticalCenter: parent.verticalCenter
                  textFormat: Text.PlainText
                  text: modelData.name
                  color: root.foreground
                  font.family: root.fontFamily
                  font.pixelSize: Style.font.bodySmall
                  elide: Text.ElideRight
                }

                MouseArea {
                  anchors.fill: parent
                  hoverEnabled: true
                  onEntered: root.previewName = modelData.name
                  onExited: if (root.previewName === modelData.name) root.previewName = ""
                  onClicked: root.selectedName = modelData.name
                }
              }
            }
          }

          Text {
            visible: root.dayGames.length === 0
            anchors.centerIn: parent
            width: parent.width
            textFormat: Text.PlainText
            text: "No games this day"
            color: root.foreground
            opacity: 0.65
            font.family: root.fontFamily
            font.pixelSize: Style.font.bodySmall
            horizontalAlignment: Text.AlignHCenter
          }
        }
      }
    }
  }
}
