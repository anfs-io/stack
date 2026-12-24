#!/usr/bin/env bats
# anfs/reference-hammerspoon over anfs/hammerspoon (anfs-k0ski): anfs/hammerspoon's init.lua runs its
# init.d file, which binds the eight nudging keys and loads BingDaily; removed, nothing is bound.
# Hammerspoon's API is stubbed and the files run by nvim's Lua (nvim -l).
#   bats packages/reference-hammerspoon/tests </dev/null

setup() {
  command -v nvim >/dev/null 2>&1 || skip "no nvim (its Lua runs the files)"
  STACK="$(cd "$BATS_TEST_DIRNAME/../../.." && pwd)"
  CFG="$BATS_TEST_TMPDIR/hs"
  mkdir -p "$CFG/init.d"
  ln -s "$STACK/packages/reference-hammerspoon/home/.hammerspoon/init.d/20-reference.lua" "$CFG/init.d/20-reference.lua"
  cat > "$BATS_TEST_TMPDIR/run.lua" <<LUA
spoon = setmetatable({}, { __index = function(t, k) local s = {}; rawset(t, k, s); return s end })
hs = {
  configdir = "$CFG",
  printf = function(fmt, ...) io.write("printf: " .. string.format(fmt, ...) .. "\n") end,
  hotkey = { bind = function(mods, key) io.write("bind " .. table.concat(mods, "+") .. " " .. key .. "\n") end },
  loadSpoon = function(name) io.write("spoon " .. name .. "\n") end,
  fs = { dir = function(d)
    if vim.fn.isdirectory(d) == 0 then error("no such directory") end
    local names = vim.fn.readdir(d)
    local i = 0
    return function() i = i + 1; return names[i] end, nil
  end },
}
dofile("$STACK/packages/hammerspoon/home/.hammerspoon/init.lua")
LUA
}

@test "the eight cmd+alt+ctrl keys and BingDaily; removed, nothing" {
  run nvim --headless -l "$BATS_TEST_TMPDIR/run.lua"
  [ "$status" -eq 0 ]
  [ "$(grep -c '^bind cmd+alt+ctrl ' <<< "$output")" -eq 8 ]
  grep -qx 'spoon BingDaily' <<< "$output"
  ! grep -q '^printf:' <<< "$output"
  rm "$CFG/init.d/20-reference.lua"
  run nvim --headless -l "$BATS_TEST_TMPDIR/run.lua"
  [ -z "$output" ]
}
