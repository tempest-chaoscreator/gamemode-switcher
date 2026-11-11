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

function heatRangeLabel(startKey, span) {
  var endKey = addMonthsKey(startKey, span - 1)
  var start = parseYmd(startKey)
  var end = parseYmd(endKey)
  var a = monthShortFromKey(startKey)
  var b = monthShortFromKey(endKey)
  if (start.getFullYear() === end.getFullYear()) return a + " – " + b + " " + end.getFullYear()
  return a + " " + start.getFullYear() + " – " + b + " " + end.getFullYear()
}

function heatColumns(startKey, span) {
  var start = parseYmd(startKey)
  var monthStart = new Date(start.getFullYear(), start.getMonth(), 1)
  var after = new Date(start.getFullYear(), start.getMonth() + span, 1)
  var monthEnd = addDays(after, -1)
  var cursor = addDays(monthStart, -((monthStart.getDay() + 6) % 7))
  var last = addDays(monthEnd, 6 - ((monthEnd.getDay() + 6) % 7))
  var columns = []
  while (cursor.getTime() <= last.getTime()) {
    var days = []
    var label = ""
    var row
    for (row = 0; row < 7; row++) {
      var date = addDays(cursor, row)
      var inRange = date.getTime() >= monthStart.getTime() && date.getTime() <= monthEnd.getTime()
      var key = ymd(date)
      if (inRange && date.getDate() === 1) label = monthShortFromKey(key)
      days.push({ ymd: key, inRange: inRange })
    }
    columns.push({ label: label, days: days })
    cursor = addDays(cursor, 7)
  }
  return columns
}

function heatKeys(columns) {
  var keys = []
  var c
  var r
  for (c = 0; c < columns.length; c++) {
    for (r = 0; r < columns[c].days.length; r++) {
      if (columns[c].days[r].inRange) keys.push(columns[c].days[r].ymd)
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

function colorFor(name, accent) {
  var palette = ["#9ece6a", "#e0af68", "#f7768e", "#bb9af7", "#7dcfff", "#ff9e64", "#73daca", "#c0caf5"]
  var hash = 0
  var text = String(name || "")
  var i
  for (i = 0; i < text.length; i++) hash = (hash * 33 + text.charCodeAt(i)) >>> 0
  var index = hash % (palette.length + 1)
  if (index === 0) return accent
  return palette[index - 1]
}

function weekEndFor(dayKey, todayKey) {
  var diff = daysBetween(dayKey, todayKey)
  if (diff < 0) diff = 0
  return addDaysKey(todayKey, -7 * Math.floor(diff / 7))
}

function heatStartFor(dayKey, todayKey) {
  var current = monthIndex(todayKey)
  var target = monthIndex(dayKey)
  if (target > current) target = current
  var steps = Math.max(0, current - target - 5)
  return fromMonthIndex(current - steps - 5)
}
