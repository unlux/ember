# Changelog

## Unreleased

- Scroll over the moon to change the redness: up for more red, down for
  less. A wheel notch moves it 5%, or about 10% through a smooth-scrolling
  app such as Mac Mouse Fix. Scrolling up while red is off turns it on
  from normal colours.
- The moon fills from the bottom with the redness, and its tooltip shows
  the percentage.
- The Redness slider gives red more room: orange turns red at about 75%
  instead of 88%. A saved redness below 100% now looks a little redder.
- `run` commands get `EMBER_STATE`, `EMBER_REDNESS`, `EMBER_TINT` and
  `EMBER_TIME_MS`, so they can match the screen's colour. `red` runs again
  when the slider moves while red is on, and the current state's command
  runs again after the Mac wakes.
- Red keeps the brightness another app sets by dimming a monitor's colour
  table, such as Vorssaint or a similar app on a monitor it can't reach over
  DDC. Before, Ember undid the dimming within 3 seconds and the screen
  flashed out of red on every brightness key press. Turning red off keeps
  that brightness too, and Ember now checks the tables twice a second.
- `run` in config.json: shell commands Ember runs when red turns on or off,
  such as switching an app to a theme that reads well in red.

## 1.2 (2026-11-01)

- Settings move to `~/.config/ember/config.json`, outside the repository, so
  updates never overwrite them. Every key is optional.
- `Ember --check-config` validates that file; a broken file shows its error
  in the menu, and Ember falls back to the default schedule.
- `scripts/show-displays.swift` reports whether each display is tinted.
- Open-source release: MIT licence, contributing guide, CI, formatter.

## 1.1 (2026-11-01)

- Redness slider in the menu, from normal colours to pure red.
- Half-second fade when red turns on or off.
- Schedule with times that keep red off, such as meetings.
- App icon.

## 1.0 (2026-10-31)

- Menu-bar toggle that turns every display red, Open at Login, and recovery
  after sleep and display changes.
