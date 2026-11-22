# cm: small things the tools share. Sourced by cm.sh; functions only.

# Age of a file, for a person: "3 min", "2 h", "4 days"
cm_age() {
  local m s
  m="$(stat -c %Y "$1" 2>/dev/null || stat -f %m "$1")"
  s=$(( $(date +%s) - m ))
  if (( s < 3600 )); then echo "$(( s / 60 )) min"
  elif (( s < 172800 )); then echo "$(( s / 3600 )) h"
  else echo "$(( s / 86400 )) days"
  fi
}

# A JSON string of <text>, printed (quotes included)
cm_json_str() {
  local s="$1"
  s="${s//\\/\\\\}"
  s="${s//\"/\\\"}"
  s="${s//$'\t'/\\t}"
  s="${s//$'\r'/\\r}"
  s="${s//$'\n'/\\n}"
  printf '"%s"' "$s"
}
