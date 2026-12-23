#!/usr/bin/env bats
# The drop-in folders (anfs-k0ski): anfs/nvim's init.lua alone is stock Neovim; a package's
# lua/config file changes it, required in name order before the plugins, and lua/filetypes after;
# that file gone, nvim is stock again. A temp HOME with every XDG_* inside; lazy.nvim is a stub
# (its setup records what it was given), so nothing is cloned.
#
#   bats packages/nvim/tests/config-d.bats

setup() {
  command -v nvim >/dev/null || skip "no nvim"
  PKG="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  T="$BATS_TEST_TMPDIR/t"
  mkdir -p "$T/home"
  T=$(cd -P "$T" && pwd -P)
  NV="$T/home/.config/nvim"
  mkdir -p "$NV/lua/config" "$NV/lua/filetypes" "$NV/lua/plugins"
  # the package's files, linked as ppm links them
  (cd "$PKG/home/.config/nvim" && find . -type f) | while read -r f; do
    mkdir -p "$(dirname "$NV/$f")"
    ln -s "$PKG/home/.config/nvim/$f" "$NV/$f"
  done
  local lazy="$T/home/.local/share/nvim/lazy/lazy.nvim/lua/lazy"
  mkdir -p "$lazy"
  cat > "$lazy/init.lua" <<'LUA'
return { setup = function(spec) vim.g.k0ski_order = (vim.g.k0ski_order or "") .. "lazy(" .. spec .. ")," end }
LUA
}

# v <lua expression>: its value, from nvim started headless with the temp HOME
v() {
  env -i PATH="$PATH" HOME="$T/home" XDG_CONFIG_HOME="$T/home/.config" XDG_DATA_HOME="$T/home/.local/share" \
    XDG_STATE_HOME="$T/home/.local/state" XDG_CACHE_HOME="$T/home/.cache" \
    timeout 30 nvim --headless -c "lua io.stdout:write(tostring($1))" -c 'qa!' </dev/null 2>&1
}

@test "anfs/nvim alone: stock options, no leader, lazy set up from lua/plugins" {
  [ "$(v 'vim.o.tabstop')" = 8 ]
  [ "$(v 'vim.g.mapleader')" = nil ]
  [ "$(v 'vim.wo.number')" = false ]
  [ "$(v 'vim.g.k0ski_order')" = "lazy(plugins)," ]
}

@test "a package's lua/config file changes nvim, before the plugins; gone, nvim is stock again" {
  mkdir -p "$T/pkg"
  printf 'vim.o.tabstop = 2\nvim.g.mapleader = ","\nvim.g.k0ski_order = (vim.g.k0ski_order or "") .. "config,"\n' > "$T/pkg/20-test.lua"
  ln -s "$T/pkg/20-test.lua" "$NV/lua/config/20-test.lua"
  [ "$(v 'vim.o.tabstop')" = 2 ]
  [ "$(v 'vim.g.mapleader')" = , ]
  [ "$(v 'vim.g.k0ski_order')" = "config,lazy(plugins)," ]
  rm "$NV/lua/config/20-test.lua"
  [ "$(v 'vim.o.tabstop')" = 8 ]
  [ "$(v 'vim.g.mapleader')" = nil ]
}

@test "lua/config in name order; lua/filetypes after the plugins" {
  printf 'vim.g.k0ski_order = (vim.g.k0ski_order or "") .. "b,"\n' > "$NV/lua/config/20-b.lua"
  printf 'vim.g.k0ski_order = (vim.g.k0ski_order or "") .. "a,"\n' > "$NV/lua/config/10-a.lua"
  printf 'vim.g.k0ski_order = (vim.g.k0ski_order or "") .. "ft,"\n' > "$NV/lua/filetypes/ruby.lua"
  : > "$NV/lua/config/notes.txt"
  [ "$(v 'vim.g.k0ski_order')" = "a,b,lazy(plugins),ft," ]
}

@test "the framework ships no option, key, theme or plugin choice" {
  # its plugin specs are the two extension points only, and they set no keys
  [ "$(cd "$PKG/home/.config/nvim/lua/plugins" && ls)" = "$(printf 'lsp.lua\ntreesitter.lua')" ]
  ! grep -q 'keymap' "$PKG/home/.config/nvim/lua/plugins/lsp.lua" "$PKG/home/.config/nvim/lua/plugins/treesitter.lua" "$PKG/home/.config/nvim/init.lua"
}
