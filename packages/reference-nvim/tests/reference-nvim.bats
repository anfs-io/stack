#!/usr/bin/env bats
# anfs/reference-nvim over anfs/nvim (anfs-k0ski): its lua/config file sets the options and the
# leader before the plugins; its plugin specs are lazy's; a later file of yours wins; removed, nvim
# is anfs/nvim's (stock) again. lazy.nvim is a stub that records the specs' folder: nothing cloned.
#   bats packages/reference-nvim/tests </dev/null

setup() {
  command -v nvim >/dev/null || skip "no nvim"
  STACK="$(cd "$BATS_TEST_DIRNAME/../../.." && pwd)"
  T="$BATS_TEST_TMPDIR/t"
  mkdir -p "$T/home"
  T=$(cd -P "$T" && pwd -P)
  NV="$T/home/.config/nvim"
  for pkg in nvim reference-nvim; do
    (cd "$STACK/packages/$pkg/home/.config/nvim" && find . -type f) | while read -r f; do
      [ -e "$NV/$f" ] && continue
      mkdir -p "$(dirname "$NV/$f")"
      ln -s "$STACK/packages/$pkg/home/.config/nvim/$f" "$NV/$f"
    done
  done
  local lazy="$T/home/.local/share/nvim/lazy/lazy.nvim/lua/lazy"
  mkdir -p "$lazy"
  printf 'return { setup = function(spec) vim.g.ref_lazy = spec end }\n' > "$lazy/init.lua"
}

v() {
  env -i PATH="$PATH" HOME="$T/home" XDG_CONFIG_HOME="$T/home/.config" XDG_DATA_HOME="$T/home/.local/share" \
    XDG_STATE_HOME="$T/home/.local/state" XDG_CACHE_HOME="$T/home/.cache" \
    timeout 30 nvim --headless -c "lua io.stdout:write(tostring($1))" -c 'qa!' </dev/null 2>&1
}

@test "the reference's options, leader and keys; lazy reads lua/plugins, where its specs are" {
  [ "$(v 'vim.g.mapleader')" = , ]
  [ "$(v 'vim.o.shiftwidth')" = 2 ]
  [ "$(v 'vim.o.expandtab')" = true ]
  [ "$(v 'vim.o.swapfile')" = false ]
  [ "$(v 'vim.fn.maparg(",w", "n") ~= ""')" = true ]
  [ "$(v 'vim.g.ref_lazy')" = plugins ]
  for spec in catppuccin telescope neo-tree oil cmp avante lualine; do
    [ -L "$NV/lua/plugins/$spec.lua" ]
  done
}

@test "a later lua/config file of yours wins; the reference removed, nvim is stock again" {
  printf 'vim.o.shiftwidth = 4\n' > "$NV/lua/config/30-me.lua"
  [ "$(v 'vim.o.shiftwidth')" = 4 ]
  rm "$NV/lua/config/30-me.lua"
  find "$NV" -type l -lname "$STACK/packages/reference-nvim/*" -delete
  [ "$(v 'vim.g.mapleader')" = nil ]
  [ "$(v 'vim.o.shiftwidth')" = 8 ]
  [ "$(v 'vim.o.swapfile')" = true ]
}
