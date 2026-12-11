# ghostty.sh — terminal colours and title by escape sequence (stack/ghostty). Portable.

# Change terminal background color (OSC 11)
set_bg() {
  printf '\e]11;%s\e\\' "$1"
}

# Change terminal foreground color (OSC 10)
set_fg() {
  printf '\e]10;%s\e\\' "$1"
}

# Reset colors to default (OSC 110/111)
reset_colors() {
  printf '\e]110\e\\'  # Reset foreground
  printf '\e]111\e\\'  # Reset background
}

# Set tab/window title (OSC 2)
tab_title() {
  printf '\e]2;%s\e\\' "$1"
}
