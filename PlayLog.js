.pragma library

function emptyLog() {
  return { version: 1, games: {}, days: {} }
}

function parseLog(text) {
  try {
    var data = JSON.parse(text || "")
    if (!data || typeof data !== "object") return emptyLog()
    if (!data.games || typeof data.games !== "object") data.games = {}
    if (!data.days || typeof data.days !== "object") data.days = {}
    return data
  } catch (e) {
    return emptyLog()
  }
}

function pad(n) {
  return (n < 10 ? "0" : "") + n
}

function ymd(date) {
  return date.getFullYear() + "-" + pad(date.getMonth() + 1) + "-" + pad(date.getDate())
}

function parseYmd(key) {
  var parts = String(key || "").split("-")
  if (parts.length !== 3) return new Date(NaN)
  return new Date(Number(parts[0]), Number(parts[1]) - 1, Number(parts[2]))
}

function startOfDay(date) {
  return new Date(date.getFullYear(), date.getMonth(), date.getDate())
}

function addDays(date, count) {
  var next = startOfDay(date)
  next.setDate(next.getDate() + count)
  return next
}

function addDaysKey(key, count) {
  return ymd(addDays(parseYmd(key), count))
}

function addMonthsKey(key, count) {
  var date = parseYmd(key)
  return ymd(new Date(date.getFullYear(), date.getMonth() + count, 1))
}

function daysBetween(earlierKey, laterKey) {
  var ms = parseYmd(laterKey).getTime() - parseYmd(earlierKey).getTime()
  return Math.round(ms / 86400000)
}

function monthIndex(key) {
  var date = parseYmd(key)
  return date.getFullYear() * 12 + date.getMonth()
}

function fromMonthIndex(index) {
  return ymd(new Date(Math.floor(index / 12), index % 12, 1))
}

function dayTotal(log, key) {
  var day = log && log.days ? log.days[key] : null
  if (!day) return 0
  var total = 0
  var id
  for (id in day) total += Number(day[id]) || 0
  return total
}

function gamesOn(log, key) {
  var day = log && log.days ? log.days[key] : null
  var grouped = {}
  if (day) {
    var id
    for (id in day) {
      var seconds = Number(day[id]) || 0
      if (seconds <= 0) continue
      var named = log.games && log.games[id] && log.games[id].name
      var name = named || id
      grouped[name] = (grouped[name] || 0) + seconds
    }
  }
  var list = []
  var name
  for (name in grouped) list.push({ name: name, seconds: grouped[name] })
  list.sort(function(a, b) {
    if (b.seconds !== a.seconds) return b.seconds - a.seconds
    return a.name < b.name ? -1 : (a.name > b.name ? 1 : 0)
  })
  return list
}

function earliestKey(log) {
  var best = ""
  var days = log && log.days ? log.days : {}
  var key
  for (key in days) {
    if (dayTotal(log, key) <= 0) continue
    if (!best || key < best) best = key
  }
  return best
}

function formatDuration(seconds) {
  seconds = Math.max(0, Math.round(Number(seconds) || 0))
  if (seconds < 60) return seconds === 0 ? "0m" : (seconds + "s")
  var minutes = Math.floor(seconds / 60)
  if (minutes < 60) return minutes + "m"
  var hours = Math.floor(minutes / 60)
  minutes = minutes % 60
  if (minutes === 0) return hours + "h"
  return hours + "h " + minutes + "m"
}

function formatWords(seconds) {
  seconds = Math.max(0, Math.round(Number(seconds) || 0))
  if (seconds <= 0) return "0 MINUTES"
  var hours = Math.floor(seconds / 3600)
  var minutes = Math.floor((seconds % 3600) / 60)
  var secs = seconds % 60
  function unit(count, word) {
    return count + " " + (count === 1 ? word : word + "S")
  }
  if (hours > 0 && minutes > 0) return unit(hours, "HOUR") + " " + unit(minutes, "MINUTE")
  if (hours > 0) return unit(hours, "HOUR")
  if (minutes > 0 && secs > 0) return unit(minutes, "MINUTE") + " " + unit(secs, "SECOND")
  if (minutes > 0) return unit(minutes, "MINUTE")
  return unit(secs, "SECOND")
}

function formatPerDay(total, days) {
  if (!days) return "0m/day"
  return formatDuration(Math.round(total / days)) + "/day"
}

function rangeSummary(log, keys) {
  var total = 0
  var i
  for (i = 0; i < keys.length; i++) total += dayTotal(log, keys[i])
  return formatDuration(total) + " · " + formatPerDay(total, keys.length)
}

function weekdayLetter(key) {
  return "SMTWTFS".charAt(parseYmd(key).getDay())
}

function weekdayShort(key) {
  return ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"][parseYmd(key).getDay()]
}

function monthShortFromKey(key) {
  return ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"][parseYmd(key).getMonth()]
}

function weekKeys(endKey) {
  var keys = []
  var i
  for (i = 6; i >= 0; i--) keys.push(addDaysKey(endKey, -i))
  return keys
}

function weekLabel(endKey, todayKey) {
  if (endKey === todayKey) return "LAST 7 DAYS"
  var startKey = addDaysKey(endKey, -6)
  var start = parseYmd(startKey)
  var end = parseYmd(endKey)
  if (start.getMonth() === end.getMonth() && start.getFullYear() === end.getFullYear())
    return start.getDate() + "–" + end.getDate() + " " + monthShortFromKey(endKey)
  if (start.getFullYear() === end.getFullYear())
    return start.getDate() + " " + monthShortFromKey(startKey) + " – " + end.getDate() + " " + monthShortFromKey(endKey)
  return start.getDate() + " " + monthShortFromKey(startKey) + " " + start.getFullYear()
    + " – " + end.getDate() + " " + monthShortFromKey(endKey) + " " + end.getFullYear()
}

function heatMonthCount() {
  return 4
}

function heatRangeLabel(startKey, span) {
  var endKey = addMonthsKey(startKey, (span || heatMonthCount()) - 1)
  var start = parseYmd(startKey)
  var end = parseYmd(endKey)
  var a = monthShortFromKey(startKey)
  var b = monthShortFromKey(endKey)
  if (start.getFullYear() === end.getFullYear()) return a + " – " + b + " " + end.getFullYear()
  return a + " " + start.getFullYear() + " – " + b + " " + end.getFullYear()
}

// Each month owns its columns. A week that crosses a month boundary becomes
// two columns, so the 1st starts a column and the other month's days in that
// week stay dim. Those dim cells, plus the month name, separate the months.
// There is no empty column between them.
function heatColumns(startKey, span) {
  if (!span) span = heatMonthCount()
  var columns = []
  var month
  for (month = 0; month < span; month++) {
    var monthKey = addMonthsKey(startKey, month)
    var monthStart = parseYmd(monthKey)
    var monthEnd = addDays(parseYmd(addMonthsKey(monthKey, 1)), -1)
    var cursor = addDays(monthStart, -((monthStart.getDay() + 6) % 7))
    var last = addDays(monthEnd, 6 - ((monthEnd.getDay() + 6) % 7))
    while (cursor.getTime() <= last.getTime()) {
      var days = []
      var label = ""
      var row
      for (row = 0; row < 7; row++) {
        var date = addDays(cursor, row)
        var inRange = date.getTime() >= monthStart.getTime() && date.getTime() <= monthEnd.getTime()
        var key = inRange ? ymd(date) : ""
        if (inRange && date.getDate() === 1) label = monthShortFromKey(key)
        days.push({ ymd: key, inRange: inRange })
      }
      columns.push({ label: label, days: days })
      cursor = addDays(cursor, 7)
    }
  }
  return columns
}

// todayKey, when set, drops days that have not happened. Those cells stay on
// the grid, but they must not dilute the per-day average.
function heatKeys(columns, todayKey) {
  var keys = []
  var c
  var r
  for (c = 0; c < columns.length; c++) {
    if (!columns[c] || !columns[c].days) continue
    for (r = 0; r < columns[c].days.length; r++) {
      var key = columns[c].days[r] && columns[c].days[r].ymd
      if (!columns[c].days[r].inRange || !key) continue
      if (todayKey && key > todayKey) continue
      keys.push(key)
    }
  }
  return keys
}

function bucket(seconds) {
  seconds = Number(seconds) || 0
  if (seconds <= 0) return 0
  if (seconds <= 30 * 60) return 1
  if (seconds <= 60 * 60) return 2
  if (seconds <= 2 * 60 * 60) return 3
  if (seconds <= 6 * 60 * 60) return 4
  return 5
}

function dayHover(log, key) {
  var games = gamesOn(log, key)
  var label = weekdayShort(key)
  if (!games.length) return label + " · 0m"
  if (games.length === 1) return label + " · " + games[0].name + " " + formatDuration(games[0].seconds)
  var parts = [label + " · " + formatDuration(dayTotal(log, key))]
  var i
  for (i = 0; i < games.length; i++)
    parts.push(games[i].name + " " + formatDuration(games[i].seconds))
  return parts.join(" · ")
}

function dayHeading(key) {
  var date = parseYmd(key)
  return date.getDate() + " " + monthShortFromKey(key) + " " + date.getFullYear()
}

// Fixed roles, in order. A game is assigned one role and keeps it. A new theme
// supplies that role's own hex. Nothing here shifts hue or saturation.
var paletteRoles = [
  "red", "orange", "yellow", "green", "cyan", "magenta", "brown",
  "bright_red", "bright_yellow", "bright_green", "bright_cyan", "bright_magenta", "bright_blue"
]

function defaultPalette() {
  return {
    red: "#f7768e",
    orange: "#eb927b",
    yellow: "#e0af68",
    green: "#9ece6a",
    cyan: "#449dab",
    magenta: "#ad8ee6",
    brown: "#75493d",
    bright_red: "#ff7a93",
    bright_yellow: "#ff9e64",
    bright_green: "#b9f27c",
    bright_cyan: "#0db9d7",
    bright_magenta: "#bb9af7",
    bright_blue: "#7da6ff",
    accent: "#7aa2f7"
  }
}

function plainHex(color) {
  var text = String(color || "").trim()
  var argb = text.match(/^#([0-9A-Fa-f]{2})([0-9A-Fa-f]{6})$/)
  if (argb) return "#" + argb[2]
  var match = text.match(/^#([0-9A-Fa-f]{6})$/)
  if (match) return "#" + match[1]
  var rgb = text.match(/^rgba?\(\s*(\d+)\s*,\s*(\d+)\s*,\s*(\d+)/i)
  if (!rgb) return ""
  function byte(value) {
    var hex = Math.max(0, Math.min(255, Number(value) || 0)).toString(16)
    return hex.length < 2 ? "0" + hex : hex
  }
  return "#" + byte(rgb[1]) + byte(rgb[2]) + byte(rgb[3])
}

function parsePalette(text, accent) {
  var found = {}
  var lines = String(text || "").split("\n")
  var i
  for (i = 0; i < lines.length; i++) {
    // Six or eight digits. plainHex keeps #RRGGBB and treats #AARRGGBB as
    // alpha plus RGB, so an eight-digit role cannot keep the alpha bytes.
    var match = lines[i].match(/^\s*([A-Za-z0-9_]+)\s*=\s*["']?(#[0-9A-Fa-f]{6,8})["']?/)
    if (match) {
      var hex = plainHex(match[2])
      if (hex) found[match[1]] = hex
    }
  }
  var fallback = defaultPalette()
  var colors = {}
  for (i = 0; i < paletteRoles.length; i++) {
    var role = paletteRoles[i]
    colors[role] = found[role] || fallback[role]
  }
  colors.accent = plainHex(accent) || found.accent || fallback.accent
  return colors
}

function roleFor(name) {
  var hash = 0
  var text = String(name || "")
  var i
  for (i = 0; i < text.length; i++) hash = (hash * 33 + text.charCodeAt(i)) >>> 0
  return paletteRoles[hash % paletteRoles.length]
}

// The most time in the whole log. A tie keeps the name that sorts first.
// One pass over the day buckets. gamesOn() would sort every day to get here.
function mostPlayed(log) {
  var totals = {}
  var days = log && log.days ? log.days : {}
  var games = log && log.games ? log.games : {}
  var key
  for (key in days) {
    var day = days[key]
    if (!day) continue
    var id
    for (id in day) {
      var seconds = Number(day[id]) || 0
      if (seconds <= 0) continue
      var named = games[id] && games[id].name
      var name = named || id
      totals[name] = (totals[name] || 0) + seconds
    }
  }
  var best = ""
  var bestSeconds = 0
  var label
  for (label in totals) {
    var total = totals[label]
    if (total > bestSeconds || (total === bestSeconds && label < best)) {
      best = label
      bestSeconds = total
    }
  }
  return best
}

function colorFor(name, palette, leader) {
  var colors = palette && palette.accent ? palette : defaultPalette()
  if (leader && String(name || "") === String(leader)) return colors.accent
  var role = roleFor(name)
  return colors[role] || defaultPalette()[role]
}

function weekEndFor(dayKey, todayKey) {
  var diff = daysBetween(dayKey, todayKey)
  if (diff < 0) diff = 0
  return addDaysKey(todayKey, -7 * Math.floor(diff / 7))
}

function heatStartFor(dayKey, todayKey) {
  var span = heatMonthCount()
  var current = monthIndex(todayKey)
  var target = monthIndex(dayKey)
  if (target > current) target = current
  var steps = Math.max(0, current - target - (span - 1))
  return fromMonthIndex(current - steps - (span - 1))
}
