-- Runtime Hyprland submap for tempest.gamemode.
-- Loaded from hyprland.lua on every config load, and via:
--   hyprctl eval "dofile([[this file]]); tempest_gamemode_keys('on'|'off')"
--
-- Only binds listed here fire while the key lock is on. Everything else,
-- including Super+Space / Super+W / Super+F, is passed through to the focused
-- window.
--
-- Super+Alt+G and the lid switches have no description. The keybindings menu
-- skips an empty Lua description, so Super+Alt+G keeps the single bindings.lua row.
--
-- A config reload destroys runtime state. hyprland.lua calls
-- tempest_gamemode_resume() after this file loads, and the hook below runs
-- again once the new config is applied.

local SUBMAP = "tempest-gamemode"

local function state_dir()
  local base = os.getenv("XDG_STATE_HOME")
  if not base or base == "" then
    base = (os.getenv("HOME") or "") .. "/.local/state"
  end
  return base .. "/omarchy/gamemode"
end

local function flag(name)
  local file = io.open(state_dir() .. "/" .. name, "r")
  if not file then
    return false
  end
  file:close()
  return true
end

local function send_shortcut_once(mods, key)
  return function()
    hl.dispatch(hl.dsp.send_key_state({ mods = mods, key = key, state = "down" }))
    hl.timer(function()
      hl.dispatch(hl.dsp.send_key_state({ mods = mods, key = key, state = "up" }))
    end, { timeout = 50, type = "oneshot" })
  end
end

local function active_window_is_terminal()
  local window = hl.get_active_window()
  if not window then
    return false
  end

  for _, tag in ipairs(window.tags or {}) do
    if tag:gsub("%*$", "") == "terminal" then
      return true
    end
  end

  return false
end

local function universal_clipboard_shortcut(default_mods, default_key, terminal_mods, terminal_key)
  return function()
    if active_window_is_terminal() then
      send_shortcut_once(terminal_mods, terminal_key)()
    else
      send_shortcut_once(default_mods, default_key)()
    end
  end
end

-- Same file the shell dispatcher reads. A listed shortcut reaches the shell
-- with no process per keypress, so repeating volume and brightness keys still
-- draw the OSD. Read once per config load; the VM is new after every reload.
local function shortcut_names()
  local found = {}
  local base = os.getenv("OMARCHY_PATH")
  if not base or base == "" then
    base = "/usr/share/omarchy"
  end
  local file = io.open(base .. "/default/omarchy/shortcuts", "r")
  if not file then
    return found
  end
  for line in file:lines() do
    local kind, target = line:match("^(%a+)%s+(%S+)%s*$")
    if kind then
      found[kind .. "." .. target] = true
    end
  end
  file:close()
  return found
end

local shortcuts = shortcut_names()

local function shell_key(kind, target, command)
  if shortcuts[kind .. "." .. target] then
    return hl.dsp.global("omarchy:" .. kind .. "." .. target)
  end
  return hl.dsp.exec_cmd(command)
end

local function cmd(keys, description, command, opts)
  opts = opts or {}
  if description then
    opts.description = description
  end
  hl.bind(keys, hl.dsp.exec_cmd(command), opts)
end

local function shortcut(keys, description, kind, target, command, opts)
  opts = opts or {}
  if description then
    opts.description = description
  end
  hl.bind(keys, shell_key(kind, target, command), opts)
end

local function define()
  hl.define_submap(SUBMAP, function()
    cmd("SUPER + ALT + G", nil, "omarchy-shell tempest.gamemode toggleMode")
    cmd("SUPER + CTRL + L", "Lock system", "omarchy-system-lock")

    -- Mixer scratchpad. Same dispatcher as ~/.config/hypr/bindings.lua.
    hl.bind("SUPER + M", hl.dsp.workspace.toggle_special("mixer"))

    for workspace = 1, 10 do
      local key = "code:" .. tostring(workspace + 9)
      hl.bind(
        "SUPER + " .. key,
        hl.dsp.focus({ workspace = tostring(workspace) }),
        { description = "Switch to workspace " .. workspace }
      )
    end

    -- Same chords as default/hypr/bindings/clipboard.lua. Terminals take
    -- Ctrl+Shift+C/V. The clipboard-manager panel stays blocked.
    hl.bind("SUPER + A", send_shortcut_once("CTRL", "A"), { description = "Select all" })
    hl.bind("SUPER + C", universal_clipboard_shortcut("CTRL", "C", "CTRL SHIFT", "C"), { description = "Universal copy" })
    hl.bind("SUPER + V", universal_clipboard_shortcut("CTRL", "V", "CTRL SHIFT", "V"), { description = "Universal paste" })
    hl.bind("SUPER + X", send_shortcut_once("CTRL", "X"), { description = "Universal cut" })

    hl.bind("ALT + TAB", hl.dsp.no_op(), { description = "Trap Alt+Tab" })
    hl.bind("ALT + SHIFT + TAB", hl.dsp.no_op(), { description = "Trap Alt+Shift+Tab" })

    cmd("PRINT", "Screenshot", "omarchy-capture-screenshot")

    shortcut("XF86AudioRaiseVolume", "Volume up", "audio", "raise", "omarchy-audio-output-volume raise", { locked = true, repeating = true })
    shortcut("XF86AudioLowerVolume", "Volume down", "audio", "lower", "omarchy-audio-output-volume lower", { locked = true, repeating = true })
    shortcut("XF86AudioMute", "Mute", "audio", "mute-toggle", "omarchy-audio-output-volume mute-toggle", { locked = true })
    cmd("XF86AudioMicMute", "Mute microphone", "omarchy-audio-input-mute", { locked = true })
    shortcut("XF86MonBrightnessUp", "Brightness up", "brightness", "raise", "omarchy-brightness-display +5%", { locked = true, repeating = true })
    shortcut("XF86MonBrightnessDown", "Brightness down", "brightness", "lower", "omarchy-brightness-display 5%-", { locked = true, repeating = true })
    cmd("SHIFT + XF86MonBrightnessUp", "Brightness maximum", "omarchy-brightness-display 100%", { locked = true, repeating = true })
    cmd("SHIFT + XF86MonBrightnessDown", "Brightness minimum", "omarchy-brightness-display 1%", { locked = true, repeating = true })
    cmd("XF86KbdBrightnessUp", "Keyboard brightness up", "omarchy-brightness-keyboard up", { locked = true, repeating = true })
    cmd("XF86KbdBrightnessDown", "Keyboard brightness down", "omarchy-brightness-keyboard down", { locked = true, repeating = true })
    cmd("XF86KbdLightOnOff", "Keyboard backlight cycle", "omarchy-brightness-keyboard cycle", { locked = true })
    cmd("XF86TouchpadToggle", "Toggle touchpad", "omarchy-toggle-touchpad", { locked = true })
    cmd("XF86TouchpadOn", "Enable touchpad", "omarchy-toggle-touchpad on", { locked = true })
    cmd("XF86TouchpadOff", "Disable touchpad", "omarchy-toggle-touchpad off", { locked = true })
    cmd("ALT + XF86AudioRaiseVolume", "Volume up precise", "omarchy-audio-output-volume +1", { locked = true, repeating = true })
    cmd("ALT + XF86AudioLowerVolume", "Volume down precise", "omarchy-audio-output-volume -1", { locked = true, repeating = true })
    cmd("ALT + XF86MonBrightnessUp", "Brightness up precise", "omarchy-brightness-display +1%", { locked = true, repeating = true })
    cmd("ALT + XF86MonBrightnessDown", "Brightness down precise", "omarchy-brightness-display 1%-", { locked = true, repeating = true })
    shortcut("XF86AudioNext", "Next track", "ipc", "media.next", "omarchy-shell media next", { locked = true })
    shortcut("ALT + XF86AudioPlay", "Next track", "ipc", "media.next", "omarchy-shell media next", { locked = true })
    shortcut("XF86AudioPause", "Pause", "ipc", "media.playPause", "omarchy-shell media playPause", { locked = true })
    shortcut("XF86AudioPlay", "Play", "ipc", "media.playPause", "omarchy-shell media playPause", { locked = true })
    shortcut("XF86AudioPrev", "Previous track", "ipc", "media.previous", "omarchy-shell media previous", { locked = true })
    shortcut("ALT + SHIFT + XF86AudioPlay", "Previous track", "ipc", "media.previous", "omarchy-shell media previous", { locked = true })
    cmd("XF86Eject", "Eject media", "eject", { locked = true })
    cmd("SHIFT + XF86AudioMute", "Switch audio output", "omarchy-audio-output-switch", { locked = true })
    cmd("SHIFT + XF86AudioPause", "Switch media source", "omarchy-audio-source-switch", { locked = true })
    cmd("SHIFT + XF86AudioPlay", "Switch media source", "omarchy-audio-source-switch", { locked = true })

    shortcut("XF86PowerOff", "Power menu", "menu", "system", "omarchy-menu toggle system", { locked = true })
    cmd("switch:on:Lid Switch", nil, "omarchy-system-lid-close", { locked = true })
    cmd("switch:off:Lid Switch", nil, "omarchy-hyprland-monitor-clamshell", { locked = true })
  end)
end

-- Keep this table in sync with the keyword fallback in gamemode.sh.
function tempest_gamemode_apply()
  hl.config({
    animations = { enabled = false },
    decoration = {
      blur = { enabled = false },
      shadow = { enabled = false },
      rounding = 0
    },
    general = {
      gaps_in = 0,
      gaps_out = 0,
      border_size = 1
    }
  })
end

function tempest_gamemode_resume()
  if not flag("active") then
    return
  end
  tempest_gamemode_apply()
  if flag("keys") then
    tempest_gamemode_keys("on")
  end
end

if not _G._tempest_gamemode_reload_hook then
  _G._tempest_gamemode_reload_hook = hl.on("config.reloaded", function()
    -- resume() during the config load already defined the submap. Clearing
    -- the ready flag here would define it a second time and duplicate binds.
    tempest_gamemode_resume()
  end)
end

function tempest_gamemode_keys(action)
  if action == "on" then
    -- Dispatching into a missing submap aborts the eval (not a pcall-able Lua
    -- error), so always define first. Redefining would duplicate binds.
    if not _G._tempest_gamemode_submap_ready then
      define()
      _G._tempest_gamemode_submap_ready = true
    end
    hl.dispatch(hl.dsp.submap(SUBMAP))
    return
  end

  hl.dispatch(hl.dsp.submap("reset"))
end
