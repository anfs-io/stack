# anfs/reference-hammerspoon

The anfs reference config (anfs-k0ski): the anfs author's own working setup, published to start from
and to show what can be customised and how. Layer `person`: it depends on its framework package and
writes only into that package's drop-in folder. Over anfs/hammerspoon (Hammerspoon, whose
`init.lua` runs `~/.hammerspoon/init.d/*.lua` in name order).

- `~/.hammerspoon/init.d/20-reference.lua`: `cmd`+`alt`+`ctrl` with `Y` `U` `B` `N` (the diagonals)
  and `H` `J` `K` `L` (left, down, up, right) nudge the focused window 10 points; the BingDaily
  Spoon sets the desktop to Bing's picture of the day, in UHD.
- `install.sh`: the Spoons it uses, AClock and BingDaily, from Hammerspoon's Spoons repository into
  `~/.hammerspoon/Spoons`.

## Making it yours

Install it as it is (`ppm install anfs/reference-hammerspoon`), then add a later file,
`~/.hammerspoon/init.d/30-<you>.lua` (`hs.hotkey.deleteAll(...)` there takes a key back). Or start
from a copy in a package of your own organisation (`<org>/hammerspoon`) and leave this package out.
Removing it leaves Hammerspoon with no hotkeys at its next reload (anfs-k0ski).
