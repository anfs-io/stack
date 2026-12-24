-- init.lua — anfs/hammerspoon: Hammerspoon, and nothing else: no hotkeys, no Spoons (anfs-k0ski).
-- Your hotkeys and Spoons go in ~/.hammerspoon/init.d/*.lua, each run in name order: a package's
-- own file (init.d/20-<organisation>.lua) or yours. Reload Hammerspoon's config to pick one up.

local dir = hs.configdir .. "/init.d"
local files = {}
local ok, iter, state = pcall(hs.fs.dir, dir)
if ok and iter then
  for name in iter, state do
    if name:match("%.lua$") then table.insert(files, name) end
  end
end
table.sort(files)
for _, name in ipairs(files) do
  local loaded, err = pcall(dofile, dir .. "/" .. name)
  if not loaded then hs.printf("init.d/%s: %s", name, err) end
end
