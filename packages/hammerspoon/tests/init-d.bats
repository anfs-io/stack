#!/usr/bin/env bats
# anfs/hammerspoon's init.lua (anfs-k0ski): alone it binds nothing; it runs ~/.hammerspoon/init.d/*.lua
# in name order, and a file that fails is said and the others still run. Hammerspoon's own API is
# stubbed (hs.configdir, hs.fs.dir, hs.printf) and the file run by nvim's Lua (nvim -l).
# Run: bats packages/hammerspoon/tests </dev/null

setup() {
  command -v nvim >/dev/null 2>&1 || skip "no nvim (its Lua runs the file)"
  INIT="$BATS_TEST_DIRNAME/../home/.hammerspoon/init.lua"
  CFG="$BATS_TEST_TMPDIR/hs"
  mkdir -p "$CFG"
  # the stub: hs.fs.dir as Hammerspoon's (an iterator over the names, . and .. included)
  cat > "$BATS_TEST_TMPDIR/run.lua" <<LUA
hs = {
  configdir = "$CFG",
  printf = function(fmt, ...) io.write("printf: " .. string.format(fmt, ...) .. "\n") end,
  fs = { dir = function(d)
    if vim.fn.isdirectory(d) == 0 then error("no such directory") end
    local names = vim.fn.readdir(d)
    table.insert(names, 1, ".."); table.insert(names, 1, ".")
    local i = 0
    return function() i = i + 1; return names[i] end, nil
  end },
}
dofile("$INIT")
LUA
}

run_init() { run nvim --headless -l "$BATS_TEST_TMPDIR/run.lua"; }

@test "alone: no init.d, nothing runs and nothing is said" {
  run_init
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "init.d's files run in name order, only .lua; a failing one is said and the rest run" {
  mkdir -p "$CFG/init.d"
  echo 'io.write("b\n")' > "$CFG/init.d/20-b.lua"
  echo 'io.write("a\n")' > "$CFG/init.d/10-a.lua"
  echo 'error("boom")' > "$CFG/init.d/15-bad.lua"
  echo 'io.write("not lua\n")' > "$CFG/init.d/notes.txt"
  run_init
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = a ]
  [[ "${lines[1]}" == "printf: init.d/15-bad.lua: "*boom* ]]
  [ "${lines[2]}" = b ]
  [ "${#lines[@]}" -eq 3 ]
}

@test "the framework binds no hotkey and loads no Spoon" {
  ! grep -nE 'hs\.hotkey|loadSpoon|spoon\.' "$INIT"
  [ ! -e "$BATS_TEST_DIRNAME/../install.sh" ]
}
