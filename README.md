# Game Mode

Private fork of [silvaio/gamemode-switcher](https://github.com/silvaio/gamemode-switcher) for this desk. One-click **Game Mode** for Omarchy.

- Do-not-disturb, stay-awake, night light off, performance power profile
- Disable Hyprland animations, blur, shadows, and gaps — then restore the previous values on exit
- **Lock system keys** (on by default): suppress Super binds and Alt+Tab so they don't pull you out of a game. Super+1–0, select all, copy/paste/cut, volume/brightness, Super+M, and Super+Alt+G stay available

The bar stays. Left-click the chip to open or close it. Right-click to enter or leave.

## Install

```sh
omarchy plugin add https://github.com/tempest-chaoscreator/gamemode-switcher.git --enable
```

Bind, in `~/.config/hypr/bindings.lua`:

```lua
o.bind("SUPER + ALT + G", "Game Mode", "omarchy-shell tempest.gamemode toggleMode")
```

Super+Alt+G is the only Game Mode chord. The key lock's copy of that chord has no description, so the keybindings menu lists the row once.

## Usage

- **Left-click** the chip to open or close it
- **Right-click** to enter or leave Game Mode
- **Super+Alt+G** does the same

Entering Game Mode shows a bottom-center alert, in the same place as the microphone mute alert. Leaving shows the matching alert. Do-not-disturb is already on, so this is not a desktop notification.

The bar, the alert, and the chip use `nf-md-gamepad_variant` in the theme accent while Game Mode is on, and `nf-md-gamepad_variant_outline` while it is off.

## Play time

While Game Mode is on, time in a focused game is written under the state directory: `$XDG_STATE_HOME/omarchy/gamemode` when that variable is set, otherwise `~/.local/state/omarchy/gamemode`. The log file there is `playtime.json`. A game is a Steam app (`steam_app_*`) or a native class or title from `~/.config/hypr/windows.lua`. The Steam client itself is not counted.

The chip opens on the last 7 days. `Day`, `Week`, and `Total` switch the page. `<` and `>` move one day, one week, or one month. A day on the week chart or the heatmap opens that day. Days that have not happened yet keep the empty-day color, do not open, and are left out of the per-day average. Today is outlined. On the week chart, today's letter uses the accent, and the day page marks that date as today. The three pages share one height, so the chip stays put while you move through the log.

The game with the most time in the log uses the theme accent. Every other game keeps one palette role, such as green, and the week bar and the day ring both use that role's hex from the current theme. The heatmap gives every month its own columns and shows four months at a time. A week that crosses a month stays as two columns, and the other month's days in that week are dim, so the months stay separate without an empty gap.

The watcher follows Hyprland's focus socket. A title change on the focused window counts. A title change on a background window does not, and neither does a title event that arrives before that window's address. It is niced, uses idle disk priority, and saves about once a minute. If the socket drops on a Hyprland reload, the watcher reconnects and keeps logging. It does not run inside the game.

## Key lock

On by default. Entering Game Mode switches Hyprland into a `tempest-gamemode` submap so desktop Super binds and Alt+Tab stop stealing keys from the game.

Still available:

- Super+1 through Super+0 — workspace switching
- Super+A / Super+C / Super+V / Super+X — select all, and universal copy / paste / cut. In a terminal, copy and paste are Ctrl+Shift+C and Ctrl+Shift+V
- Super+M — mixer scratchpad
- Super+Ctrl+L — lock the screen
- Volume, brightness, media keys, and the power key. When Omarchy registers that shortcut, the key talks to the shell directly and the on-screen display still appears
- Screenshot (Print) and the lid switch
- Super+Alt+G — leave Game Mode
- Right-click the chip — always works

A Hyprland reload keeps an open session. The key lock comes back only if it was on.

Turn the lock off from the chip if you want desktop binds while Game Mode is optimizing everything else.

Do not add a personal `gamemode` submap in `bindings.lua`. It fights this one.

## Settings

| Key | Default | Meaning |
|---|---|---|
| `lockKeys` | `true` | Enter Game Mode suppresses Hyprland Super binds and Alt+Tab. Workspaces 1–10, select all, copy/paste/cut, and Super+M stay available. |

## Dependencies

Ships with Omarchy: `hyprctl`, `jq`, `python3`, and usually `powerprofilesctl`.

## Remove

Exit Game Mode first so notifications, idle, the power profile, and Hyprland settings are restored. Then:

```sh
omarchy plugin remove tempest.gamemode
```

## License

MIT. Upstream is silvaio/gamemode-switcher.
