# The 1password plugin under vsm's suites (stack/vsm's tests/helper.bash; VSM_TEST_PLUGIN=<this
# file>): the plugin linked as ppm would, and `op` a stub serving the backend files vsm's helper
# writes (accounts.tsv, vaults/<id>.tsv, items/<id>/<vault>.tsv, next-id), shaped like op 2.39's
# JSON. No jq (the plugin reads with yq; vsm's helper puts a jq that fails first on PATH):
#   op account list          [{url, email, user_uuid, account_uuid}]
#   op account get           {id, name, domain, type: BUSINESS|TEAM|INDIVIDUAL|FAMILY, state, created_at}
#   op vault list            [{id, name, content_version, created_at, updated_at, items}]
#   op vault get <v>|-       {id, name, description (when there is one), attribute_version,
#                             content_version, items, type: PERSONAL|EVERYONE|USER_CREATED, ...}
#                            (-: one object per vault of the array on stdin, a stream)
#   op vault create, edit    the vault's object; edit prints nothing
#   op item list --vault V   [{id, title, version, vault: {id, name}, category, created_at, updated_at}]
#   op item get <i>|-        the whole item, its fields' values included (as op prints them):
#                            {id, title, ..., fields: [{id, type, label, value}]}; -: a stream
#   op item create -         the JSON template on stdin (title, category, fields); prints the item
#   op item move <i>         --current-vault, --destination-vault: a new id; prints the item (or
#                            nothing, when $VSM_TEST_BACKEND/op-move-quiet exists)
# Each call is logged to $OPLOG: its argv, then whether OP_SERVICE_ACCOUNT_TOKEN reached it.

OP_PKG=$(cd "${BASH_SOURCE[0]%/*}/.." && pwd -P)

PT=1password

plugin_setup() {
  ln -s "$OP_PKG/home/.local/lib/vsm.d/1password" "$HOME/.local/lib/vsm.d/1password"
  export OPLOG="$BATS_TEST_TMPDIR/op.log"
  : > "$OPLOG"
  cat > "$STUB/op" <<'EOF'
#!/usr/bin/env bash
B=${VSM_TEST_BACKEND:?}
{ printf 'op'; printf ' %s' "$@"; printf '\n'; echo "token=${OP_SERVICE_ACCOUNT_TOKEN:+set}"; } >> "$OPLOG"
account="" desc="" vault="" title="" cur="" dest="" words=()
while (( $# )); do
  case $1 in
    --account) account=$2; shift 2 ;;
    --format|--category) shift 2 ;;
    --description) desc=$2; shift 2 ;;
    --vault) vault=$2; shift 2 ;;
    --title) title=$2; shift 2 ;;
    --current-vault) cur=$2; shift 2 ;;
    --destination-vault) dest=$2; shift 2 ;;
    --*) shift ;;
    *) words+=("$1"); shift ;;
  esac
done
vf="$B/vaults/$account.tsv"
js() {   # a JSON string
  local s="$1"
  s=${s//\\/\\\\} s=${s//\"/\\\"} s=${s//$'\t'/\\t} s=${s//$'\n'/\\n}
  printf '"%s"' "$s"
}
split() { local l=${1//$'\t'/$'\x1f'}; IFS=$'\x1f' read -ra c <<< "$l"; }   # a TSV line into c
need_account() { [[ -n "$account" ]] || { echo '[ERROR] no account: sign in or pass --account' >&2; exit 1; }; }
known_account() { awk -F'\t' -v id="$account" '$1 == id { f = 1 } END { exit !f }' "$B/accounts.tsv" 2>/dev/null ||
  { echo "[ERROR] no account found for filter $account" >&2; exit 1; }; }
has_vault() { [[ -f "$vf" ]] && awk -F'\t' -v n="$1" '$1 == n { f = 1 } END { exit !f }' "$vf"; }
need_vault() { has_vault "$1" || { echo "[ERROR] \"$1\" isn't a vault in this account. Specify the vault with its ID or name." >&2; exit 1; }; }
vault_json() {   # the vault's object, from its line
  local line t
  line=$(awk -F'\t' -v n="$1" '$1 == n' "$vf" 2>/dev/null | head -1)
  split "$line"
  case ${c[2]:-} in private) t=PERSONAL ;; shared) t=EVERYONE ;; *) t=USER_CREATED ;; esac
  printf '{"id":%s,"name":%s' "$(js "V-${c[0]}")" "$(js "${c[0]}")"
  [[ -z "${c[1]:-}" ]] || printf ',"description":%s' "$(js "${c[1]}")"
  printf ',"attribute_version":1,"content_version":3,"items":0,"type":"%s","created_at":"2026-01-01T00:00:00Z","updated_at":"2026-01-01T00:00:00Z"}\n' "$t"
}
next_id() { local n=0; [[ ! -f "$B/next-id" ]] || n=$(< "$B/next-id"); n=$((n + 1)); echo "$n" > "$B/next-id"; echo "ITEM$n"; }
itemf() { echo "$B/items/$account/$1.tsv"; }
# the line of an item in vault <v>, by id or title (the first)
item_line() { local f; f=$(itemf "$1"); [[ -f "$f" ]] && awk -F'\t' -v x="$2" '$1 == x || $2 == x { print; exit }' "$f"; }
item_short() {   # op item list's object, from a line, in vault <v>
  split "$2"
  printf '{"id":%s,"title":%s,"version":1,"vault":{"id":%s,"name":%s},"category":%s,"created_at":"2026-01-01T00:00:00Z","updated_at":%s}' \
    "$(js "${c[0]}")" "$(js "${c[1]}")" "$(js "V-$1")" "$(js "$1")" "$(js "${c[2]}")" "$(js "${c[3]}")"
}
item_full() {    # op item get's object, values and all
  local i sep=""
  split "$2"
  printf '{"id":%s,"title":%s,"version":1,"vault":{"id":%s,"name":%s},"category":%s,"created_at":"2026-01-01T00:00:00Z","updated_at":%s,"fields":[' \
    "$(js "${c[0]}")" "$(js "${c[1]}")" "$(js "V-$1")" "$(js "$1")" "$(js "${c[2]}")" "$(js "${c[3]}")"
  for (( i = 4; i < ${#c[@]}; i += 2 )); do
    printf '%s{"id":%s,"type":"CONCEALED","label":%s,"value":%s}' "$sep" "$(js "${c[i]}")" "$(js "${c[i]}")" "$(js "${c[i+1]:-}")"
    sep=,
  done
  printf ']}\n'
}
case "${words[0]:-} ${words[1]:-}" in
  "account list")
    [[ ! -e "$B/down-accounts" ]] || { echo '[ERROR] the app is locked' >&2; exit 1; }
    sep="" ; printf '['
    if [[ -f "$B/accounts.tsv" ]]; then
      while IFS= read -r line; do
        split "$line"
        printf '%s{"url":%s,"email":%s,"user_uuid":%s,"account_uuid":%s}' "$sep" "$(js "${c[1]}")" "$(js "${c[2]}")" "$(js "U${c[0]}")" "$(js "${c[0]}")"
        sep=,
      done < "$B/accounts.tsv"
    fi
    printf ']\n' ;;
  "account get")
    need_account; known_account
    [[ ! -e "$B/down-info" ]] || { echo '[ERROR] authorization timeout' >&2; exit 1; }
    split "$(awk -F'\t' -v id="$account" '$1 == id' "$B/accounts.tsv" | head -1)"
    case ${c[3]} in business) t=BUSINESS ;; teams) t=TEAM ;; individual) t=INDIVIDUAL ;; families) t=FAMILY ;; *) t=UNKNOWN ;; esac
    printf '{"id":%s,"name":%s,"domain":%s,"type":"%s","state":"ACTIVE","created_at":"2020-01-01T00:00:00Z"}\n' \
      "$(js "${c[0]}")" "$(js "${c[1]%%.*}")" "$(js "${c[1]}")" "$t" ;;
  "vault list")
    need_account; known_account
    [[ ! -e "$B/down-vaults" ]] || { echo '[ERROR] the app is locked' >&2; exit 1; }
    sep="" ; printf '['
    if [[ -f "$vf" ]]; then
      while IFS= read -r line; do
        split "$line"
        printf '%s{"id":%s,"name":%s,"content_version":3,"created_at":"2026-01-01T00:00:00Z","updated_at":"2026-01-01T00:00:00Z","items":0}' \
          "$sep" "$(js "V-${c[0]}")" "$(js "${c[0]}")"
        sep=,
      done < "$vf"
    fi
    printf ']\n' ;;
  "vault get")
    need_account; known_account
    if [[ "${words[2]:-}" == - ]]; then
      yq -p json -o yaml -r '.[].name' | while IFS= read -r n; do vault_json "$n"; done
    else
      need_vault "${words[2]:-}"
      vault_json "${words[2]}"
    fi ;;
  "vault create")
    need_account; known_account
    ! has_vault "${words[2]}" || { echo "[ERROR] a vault named ${words[2]} exists" >&2; exit 1; }
    mkdir -p "$B/vaults"
    printf '%s\t%s\t\n' "${words[2]}" "$desc" >> "$vf"
    vault_json "${words[2]}" ;;
  "vault edit")
    need_account; known_account
    need_vault "${words[2]}"
    awk -F'\t' -v OFS='\t' -v n="${words[2]}" -v d="$desc" '$1 == n { $2 = d } { print }' "$vf" > "$vf.new" &&
      mv "$vf.new" "$vf" ;;
  "item list")
    need_account; known_account
    [[ ! -e "$B/down-items" ]] || { echo '[ERROR] the app is locked' >&2; exit 1; }
    need_vault "$vault"
    sep="" ; printf '['
    f=$(itemf "$vault")
    if [[ -f "$f" ]]; then
      while IFS= read -r line; do
        [[ -n "$line" ]] || continue
        printf '%s' "$sep"; item_short "$vault" "$line"; sep=,
      done < "$f"
    fi
    printf ']\n' ;;
  "item get")
    need_account; known_account
    if [[ "${words[2]:-}" == - ]]; then
      # the list's objects: each by its id, in its vault
      yq -p json -o yaml -r '.[] | [.id, .vault.name] | join("\t")' | while IFS=$'\t' read -r i v; do
        line=$(item_line "$v" "$i") && item_full "$v" "$line"
      done
    else
      need_vault "$vault"
      line=$(item_line "$vault" "${words[2]:-}") || { echo "[ERROR] \"${words[2]:-}\" isn't an item in the \"$vault\" vault." >&2; exit 1; }
      [[ -n "$line" ]] || { echo "[ERROR] \"${words[2]:-}\" isn't an item in the \"$vault\" vault." >&2; exit 1; }
      item_full "$vault" "$line"
    fi ;;
  "item create")
    need_account; known_account
    need_vault "$vault"
    [[ "${words[2]:-}" == - ]] || { echo '[ERROR] the stub takes the template on stdin only' >&2; exit 2; }
    tpl=$(cat)
    [[ -n "$title" ]] || title=$(yq -p json -o yaml -r '.title // ""' <<< "$tpl")
    cat_=$(yq -p json -o yaml -r '.category // "LOGIN"' <<< "$tpl")
    id=$(next_id)
    line="$id"$'\t'"$title"$'\t'"$cat_"$'\t'"2026-12-12T00:00:00Z"
    while IFS= read -r fl; do
      [[ -n "$fl" ]] && line+=$'\t'"$fl"
    done < <(yq -p json -o yaml -r '(.fields // [])[] | [(.label // .id), (.value // "")] | join("\t")' <<< "$tpl")
    mkdir -p "$B/items/$account"
    printf '%s\n' "$line" >> "$(itemf "$vault")"
    item_full "$vault" "$line" ;;
  "item move"|"item mv")
    need_account; known_account
    need_vault "$cur"; need_vault "$dest"
    f=$(itemf "$cur")
    line=$(item_line "$cur" "${words[2]:-}") && [[ -n "$line" ]] || { echo "[ERROR] \"${words[2]:-}\" isn't an item in the \"$cur\" vault." >&2; exit 1; }
    awk -F'\t' -v x="${line%%$'\t'*}" '$1 != x' "$f" > "$f.new" && mv "$f.new" "$f"
    id=$(next_id)
    line="$id"$'\t'"${line#*$'\t'}"
    printf '%s\n' "$line" >> "$(itemf "$dest")"
    [[ -e "$B/op-move-quiet" ]] || item_full "$dest" "$line" ;;
  *) echo "[ERROR] the op stub does not know: ${words[*]}" >&2; exit 2 ;;
esac
EOF
  chmod +x "$STUB/op"
}

test_ref() { printf 'op://%s/%s/%s\n' "$1" "$2" "${3:-credential}"; }

# The provider a secret into <vault> of <account> names: the account's
test_prov() { printf '%s\n' "$1"; }

# The field an item holds its value in when none is named; the category of backend_item's items
TEST_FIELD=credential TEST_CATEGORY=API_CREDENTIAL

# What vsm init says of an account of plan <plan>: every 1Password plan can have service accounts
test_remote() {
  case "$1" in business) echo "remote true (BUSINESS)" ;; teams) echo "remote true (TEAM)" ;;
    individual) echo "remote true (INDIVIDUAL)" ;; families) echo "remote true (FAMILY)" ;; esac
}

# provider_lines <id> [cache_ttl] [max_cache_ttl]: the plugin's lines for an account
provider_lines() {
  printf 'type = "1password"\naccount = "%s"\n' "$1"
  [[ -z "${2:-}" ]] || printf 'cache_ttl = "%s"\n' "$2"
  [[ -z "${3:-}" ]] || printf 'max_cache_ttl = "%s"\n' "$3"
}

# The arguments of every op call (the value must never be there)
plugin_argv() { grep -v '^token=' "$OPLOG" 2>/dev/null || true; }

# How item mv shows a reference's change, <from> -> <to> (an account roteoh's):
# test_change <from vault> <to vault> <item> [field] [the item after the move]
test_change() { printf '%s -> %s\n' "$(test_ref "$1" "$3" "${4:-}")" "$(test_ref "$2" "${5:-$3}" "${4:-}")"; }

# Whether a move gives the item a new id; whether a reference into an undeclared vault is read
TEST_MOVE_NEW_ID=true TEST_REF_UNDECLARED=true

# The type's own keys of a declared vault, as vaults.yml lines (vsm vault record writes them):
# test_vault_keys <account id> <vault>
test_vault_keys() { :; }
