# stack/herdr-app — the Herdr desktop app, on stack/herdr's herdr-core
#
# Installs nothing: there is no cask, and the app updates itself. post_install says where to get it
# and sets one key in the app's own settings, `"updates": "notify"`. Without it the app updates
# herdr-core by itself every hour (its default, "auto"). With it, it offers the update and you
# choose. The file is the app's: only that key is ever written. "auto" is what the app writes as no
# key at all, so the key is set when it is missing or "auto". A choice of "off" or "notify" is
# kept. post_remove takes the key out again, but only if it still says "notify".
#
# The app finds the core stack/herdr installed (~/.local/bin/herdr-core) and installs none of its
# own (remote-agents/01, fact 2).

# The app's settings.json: $HERDR_APP_HOME, else $XDG_CONFIG_HOME/herdr-app, as the app reads it
_herdr_app_settings() {
  printf '%s/settings.json\n' "${HERDR_APP_HOME:-${XDG_CONFIG_HOME:-$HOME/.config}/herdr-app}"
}

# <file> <yq expression>: rewrites <file> through yq (JSON in, JSON out), atomically. Fails, and
# leaves the file as it was, when it is not a JSON object.
_herdr_app_edit() {
  local file="$1" expr="$2" tmp
  [[ "$(yq -p json -o json 'type' "$file" 2>/dev/null)" == '"!!map"' ]] || return 1
  tmp=$(mktemp "$file.XXXXXX") || return 1
  if yq -p json -o json -I 2 "$expr" "$file" > "$tmp" 2>/dev/null; then
    mv -f "$tmp" "$file"
  else
    rm -f "$tmp"
    return 1
  fi
}

# Ensures "updates" is not auto; prints what it did: set, created, kept <value>
herdr_app_settings_install() {
  local file current
  file=$(_herdr_app_settings)
  if [[ ! -e "$file" ]]; then
    mkdir -p "${file%/*}" && printf '{\n  "updates": "notify"\n}\n' > "$file" || return 1
    echo created
    return 0
  fi
  current=$(yq -p json -o json '.updates // ""' "$file" 2>/dev/null) || return 1
  case "$current" in
    '"off"' | '"notify"') echo "kept ${current//\"/}" ;;
    *) _herdr_app_edit "$file" '.updates = "notify"' || return 1; echo set ;;
  esac
}

# Takes "updates" out only when it is our "notify"; prints removed or kept
herdr_app_settings_remove() {
  local file current
  file=$(_herdr_app_settings)
  [[ -e "$file" ]] || { echo kept; return 0; }
  current=$(yq -p json -o json '.updates // ""' "$file" 2>/dev/null) || return 1
  if [[ "$current" == '"notify"' ]]; then
    _herdr_app_edit "$file" 'del(.updates)' || return 1
    echo removed
  else
    echo kept
  fi
}

post_install() {
  local file did
  file=$(_herdr_app_settings)
  if did=$(herdr_app_settings_install); then
    case "$did" in
      created | set) did="set \"updates\": \"notify\" in $file (the app offers updates of itself and the core; you choose)" ;;
      kept*) did="kept your \"updates\": \"${did#kept }\" in $file" ;;
    esac
  else
    ppm_fail "stack/herdr-app: $file is not a JSON object; left as it is. Set \"updates\": \"notify\" in it, or choose Notify in the app's Settings → Updates"
    did="could not set \"updates\" in $file"
  fi
  user_message "The Herdr app is not installed by ppm (no cask; it updates itself). Get it from https://herdr.dev/download/
or: curl -fsSL https://releases.herdr.dev/app/install.sh | sh
It goes into ~/Applications/Herdr.app (Apple silicon only) and uses stack/herdr's herdr-core (~/.local/bin/herdr-core).
Settings: $did."
}

post_remove() {
  ${keep_tracker:-false} && return 0
  local file did
  file=$(_herdr_app_settings)
  did=$(herdr_app_settings_remove) || did="could not edit"
  [[ "$did" == removed ]] && did="took \"updates\": \"notify\" out of $file" || did="left $file as it is"
  user_message "The Herdr app itself stays (~/Applications/Herdr.app; drag it to the Trash to remove it). Settings: $did."
}
