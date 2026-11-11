.pragma library

// One bar widget is created per monitor. Both see the same state change.
// Keep a single alert: a second show of the same state inside this window is
// the other monitor's copy, not a new toggle.
var lastOn = null
var lastAt = 0

function take(on) {
  var now = Date.now()
  if (lastOn === on && (now - lastAt) < 400) return false
  lastOn = on
  lastAt = now
  return true
}
