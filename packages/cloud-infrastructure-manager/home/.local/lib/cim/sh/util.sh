# cim: small things shared. Sourced by cim.sh; functions only.

# Age of a file, for a person: "3 min", "2 h", "4 days"
cim_age() {
  local m
  m="$(stat -c %Y "$1" 2>/dev/null || stat -f %m "$1")"
  cim_age_of "$m"
}

# Age of an epoch, for a person
cim_age_of() {
  local s=$(( $(date +%s) - $1 ))
  if (( s < 3600 )); then echo "$(( s / 60 )) min"
  elif (( s < 172800 )); then echo "$(( s / 3600 )) h"
  else echo "$(( s / 86400 )) days"
  fi
}

# A JSON string of <text>, printed (quotes included)
cim_json_str() {
  local s="$1"
  s="${s//\\/\\\\}"
  s="${s//\"/\\\"}"
  s="${s//$'\t'/\\t}"
  s="${s//$'\r'/\\r}"
  s="${s//$'\n'/\\n}"
  printf '"%s"' "$s"
}

# A command line as a person would type it: a word is quoted only when it needs to be, and a path
# under $HOME starts with ~/ (which the shell expands again when it is pasted)
cim_cmdline() {
  local a out="" q="'"
  for a in "$@"; do
    # shellcheck disable=SC2088 # a ~ to print, not to expand
    [[ "$a" != "$HOME"/* || ! "${a#"$HOME"/}" =~ ^[A-Za-z0-9_./=:,@%+-]+$ ]] || a="~/${a#"$HOME"/}"
    if [[ "$a" =~ ^[A-Za-z0-9_./=:,@%+~-]+$ ]]; then out+="$a "
    else out+="$q${a//$q/$q\\$q$q}$q "
    fi
  done
  printf '%s\n' "${out% }"
}

# Where a child's own output goes, as it runs (a playbook's, tofu's, a check's): stdout, or
# stderr under --json, whose stdout is JSON Lines alone
cim_out_fd() {
  if declare -F anfs_json_on >/dev/null && anfs_json_on; then echo 2; else echo 1; fi
}

# Print a command as it is run, then run it: every action says what it does
cim_run() {
  printf '$ %s\n' "$(cim_cmdline "$@")" >&2
  "$@"
}
