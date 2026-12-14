# The bitwarden plugin under vsm's suites (stack/vsm's tests/helper.bash; VSM_TEST_PLUGIN=<this
# file>): the plugin and stack/bitwarden's library linked as ppm would, and `bw` a stub serving the
# backend files vsm's helper writes (accounts.tsv, vaults/<id>.tsv, items/<id>/<vault>.tsv,
# next-id), shaped like bw 2026.11's JSON. An account is a profile: the stub knows it by
# BITWARDENCLI_APPDATA_DIR ("<bw's directory> <id>"), and the plugin finds the profiles by those
# directories (plugin_account_added makes one). A vault is a collection, its id C-<name>, in the
# organization ORG-<account>:
#   bw status                      {serverUrl, lastSync, userEmail, userId, status: locked|unlocked}
#                                  (unlocked: BW_SESSION in its environment); unauthenticated
#   bw list collections            [{id, organizationId, name, externalId}]
#   bw list organizations          [{id, name}]; list org-members [{id, userId, email}]
#   bw create org-collection       base64 JSON on stdin: the vault
#   bw list items --collectionid   [{id, organizationId, collectionIds, type: 1, name, notes,
#                                  login: {username, password, totp, uris}, fields: [{name, value,
#                                  type}], revisionDate}], values and all (as bw prints them);
#                                  a label password, username, notes or totp is the login's
#   bw get item <id>, create item  (base64 JSON on stdin), edit item-collections <id> (base64 JSON
#                                  array on stdin): the item
#   bw lock, sync, unlock --raw    (unlock prints sess-UNLOCKED)
# Every call needs no session but status, lock, unlock, login (else "Vault is locked.", 1). Each
# call is logged to $BWLOG: its argv, then the profile and whether BW_SESSION reached it.

BW_PKG=$(cd "${BASH_SOURCE[0]%/*}/.." && pwd -P)

PT=bitwarden

plugin_setup() {
  ln -s "$BW_PKG/home/.local/lib/vsm.d/bitwarden" "$HOME/.local/lib/vsm.d/bitwarden"
  ln -s "$BW_PKG/home/.local/lib/bitwarden" "$HOME/.local/lib/bitwarden"
  # never the real keychain: the library keeps its entries in files here
  export BITWARDEN_TEST_KEYCHAIN="$BATS_TEST_TMPDIR/keychain" BITWARDEN_TEST_OS=linux
  # the session a `bitwarden unlock` would give, as a shell's own BW_SESSION
  export BW_SESSION=sess-TEST
  unset BITWARDENCLI_APPDATA_DIR
  export BWLOG="$BATS_TEST_TMPDIR/bw.log"
  : > "$BWLOG"
  cat > "$STUB/bw" <<'EOF'
#!/usr/bin/env bash
B=${VSM_TEST_BACKEND:?}
acct=default
[[ -z "${BITWARDENCLI_APPDATA_DIR:-}" ]] || acct=${BITWARDENCLI_APPDATA_DIR##*Bitwarden CLI }
{ printf 'bw'; printf ' %s' "$@"; printf '\n'; echo "profile=$acct session=${BW_SESSION:+set}"; } >> "$BWLOG"
words=() colid="" orgid=""
while (( $# )); do
  case $1 in
    --session) echo "[stub] --session in argv" >&2; echo "SESSION-IN-ARGV" >> "$BWLOG"; exit 3 ;;
    --collectionid) colid=$2; shift 2 ;;
    --organizationid) orgid=$2; shift 2 ;;
    --*) shift ;;
    *) words+=("$1"); shift ;;
  esac
done
js() { local s="$1"; s=${s//\\/\\\\} s=${s//\"/\\\"} s=${s//$'\t'/\\t} s=${s//$'\n'/\\n}; printf '"%s"' "$s"; }
split() { local l=${1//$'\t'/$'\x1f'}; IFS=$'\x1f' read -ra c <<< "$l"; }
line_of() { awk -F'\t' -v id="$acct" '$1 == id' "$B/accounts.tsv" 2>/dev/null | head -1; }
need_login() { [[ -n "$(line_of)" ]] || { echo "You are not logged in." >&2; exit 1; }; }
need_session() { need_login; [[ -n "${BW_SESSION:-}" ]] || { echo "Vault is locked." >&2; exit 1; }; }
vf="$B/vaults/$acct.tsv"
vault_of_col() { printf '%s' "${1#C-}"; }
itemf() { echo "$B/items/$acct/$1.tsv"; }
next_id() { local n=0; [[ ! -f "$B/next-id" ]] || n=$(< "$B/next-id"); n=$((n + 1)); echo "$n" > "$B/next-id"; echo "ITEM$n"; }
item_json() {   # an item from its line, in vault <v>
  local v="$1" i sep="" user=null pass=null totp=null notes=null fields=""
  split "$2"
  for (( i = 4; i < ${#c[@]}; i += 2 )); do
    case ${c[i]} in
      username) user=$(js "${c[i+1]:-}") ;;
      password) pass=$(js "${c[i+1]:-}") ;;
      totp) totp=$(js "${c[i+1]:-}") ;;
      notes) notes=$(js "${c[i+1]:-}") ;;
      *) fields+="$sep{\"name\":$(js "${c[i]}"),\"value\":$(js "${c[i+1]:-}"),\"type\":1}"; sep=, ;;
    esac
  done
  printf '{"object":"item","id":%s,"organizationId":%s,"collectionIds":[%s],"folderId":null,"type":1,"name":%s,"notes":%s,"login":{"username":%s,"password":%s,"totp":%s,"uris":[]},"fields":[%s],"revisionDate":%s}' \
    "$(js "${c[0]}")" "$(js "ORG-$acct")" "$(js "C-$v")" "$(js "${c[1]}")" "$notes" "$user" "$pass" "$totp" "$fields" "$(js "${c[3]}")"
}
find_item() {   # the vault and line of item id <i>, into fv fl
  local f
  fv="" fl=""
  for f in "$B/items/$acct"/*.tsv; do
    [[ -f "$f" ]] || continue
    fl=$(awk -F'\t' -v x="$1" '$1 == x { print; exit }' "$f")
    [[ -z "$fl" ]] || { fv=${f##*/}; fv=${fv%.tsv}; return 0; }
  done
  return 1
}
case "${words[0]:-} ${words[1]:-}" in
  "status ")
    [[ ! -e "$B/down-accounts" ]] || { echo 'bw: cannot read its data' >&2; exit 1; }
    line=$(line_of)
    if [[ -z "$line" ]]; then echo '{"serverUrl":null,"lastSync":null,"status":"unauthenticated"}'; exit 0; fi
    split "$line"
    st=locked; [[ -z "${BW_SESSION:-}" ]] || st=unlocked
    printf '{"serverUrl":%s,"lastSync":"2026-12-15T00:00:00.000Z","userEmail":%s,"userId":%s,"status":"%s"}\n' \
      "$(js "https://${c[1]}")" "$(js "${c[2]}")" "$(js "U$acct")" "$st" ;;
  "lock "|"sync ") need_login; echo "ok" ;;
  "login ")
    [[ ! -e "$B/down-info" ]] || { echo 'bw: cannot reach the server' >&2; exit 1; }
    need_login; echo "You are logged in!" ;;
  "unlock ") need_login; echo "sess-UNLOCKED" ;;
  "list collections")
    need_session
    [[ ! -e "$B/down-vaults" ]] || { echo 'bw: the server is down' >&2; exit 1; }
    sep=""; printf '['
    if [[ -f "$vf" ]]; then
      while IFS= read -r line; do
        split "$line"
        printf '%s{"object":"collection","id":%s,"organizationId":%s,"name":%s,"externalId":null}' "$sep" "$(js "C-${c[0]}")" "$(js "ORG-$acct")" "$(js "${c[0]}")"
        sep=,
      done < "$vf"
    fi
    printf ']\n' ;;
  "list organizations") need_session; printf '[{"object":"organization","id":%s,"name":"Org"}]\n' "$(js "ORG-$acct")" ;;
  "list org-members") need_session; printf '[{"object":"org-member","id":%s,"userId":%s,"email":"me"}]\n' "$(js "M-$acct")" "$(js "U$acct")" ;;
  "create org-collection")
    need_session
    j=$(base64 -d)
    name=$(yq -p json -o yaml -r '.name' <<< "$j")
    printf '%s\n' "$j" > "$B/last-collection.json"
    mkdir -p "$B/vaults"
    printf '%s\t\t\n' "$name" >> "$vf"
    printf '{"id":%s,"name":%s}\n' "$(js "C-$name")" "$(js "$name")" ;;
  "list items")
    need_session
    [[ ! -e "$B/down-items" ]] || { echo 'bw: the server is down' >&2; exit 1; }
    v=$(vault_of_col "$colid")
    sep=""; printf '['
    f=$(itemf "$v")
    if [[ -f "$f" ]]; then
      while IFS= read -r line; do
        [[ -n "$line" ]] || continue
        printf '%s' "$sep"; item_json "$v" "$line"; sep=,
      done < "$f"
    fi
    printf ']\n' ;;
  "get item")
    need_session
    find_item "${words[2]:-}" || { echo "Not found." >&2; exit 1; }
    item_json "$fv" "$fl"; echo ;;
  "create item")
    need_session
    j=$(base64 -d)
    v=$(vault_of_col "$(yq -p json -o yaml -r '.collectionIds[0] // ""' <<< "$j")")
    id=$(next_id)
    line="$id"$'\t'"$(yq -p json -o yaml -r '.name' <<< "$j")"$'\tAPI_CREDENTIAL\t2026-12-12T00:00:00Z'
    while IFS= read -r fl; do
      [[ -n "$fl" ]] && line+=$'\t'"$fl"
    done < <(yq -p json -o yaml -r '[{"n": "username", "v": (.login.username // "")}, {"n": "password", "v": (.login.password // "")},
        {"n": "notes", "v": (.notes // "")}] + [(.fields // [])[] | {"n": .name, "v": (.value // "")}]
      | .[] | select(.v != "") | [.n, .v] | join("\t")' <<< "$j")
    mkdir -p "$B/items/$acct"
    printf '%s\n' "$line" >> "$(itemf "$v")"
    item_json "$v" "$line"; echo ;;
  "edit item-collections")
    need_session
    find_item "${words[2]:-}" || { echo "Not found." >&2; exit 1; }
    to=$(base64 -d | yq -p json -o yaml -r '.[]' | while IFS= read -r col; do [[ "$col" == "C-$fv" ]] || { vault_of_col "$col"; echo; }; done | head -1)
    [[ -n "$to" ]] || { echo "[stub] no new collection" >&2; exit 2; }
    f=$(itemf "$fv")
    awk -F'\t' -v x="${words[2]}" '$1 != x' "$f" > "$f.new" && mv "$f.new" "$f"
    printf '%s\n' "$fl" >> "$(itemf "$to")"
    item_json "$to" "$fl"; echo ;;
  *) echo "[stub] bw does not know: ${words[*]}" >&2; exit 2 ;;
esac
EOF
  chmod +x "$STUB/bw"
}

# vsm's helper calls it for each account the backend sees: bw's directory for its profile
plugin_account_added() { mkdir -p "$HOME/.config/Bitwarden CLI $1"; }

# The value fnox reads (<item>/<field>), the field password by default
test_ref() { printf '%s/%s\n' "$2" "${3:-password}"; }

# The provider a secret into <vault> of <account> names: the vault's own
test_prov() { local s="${2,,}"; printf '%s-%s\n' "$1" "${s//[^a-z0-9_-]/-}"; }

# The field an item holds its value in when none is named; the category of backend_item's items
TEST_FIELD=password TEST_CATEGORY=login

# What vsm init says of an account: every Bitwarden account can have a personal API key
test_remote() { echo "remote true (API key)"; }

# provider_lines <id> [cache_ttl] [max_cache_ttl] [vault]: the plugin's lines for a vault
provider_lines() {
  printf 'type = "bitwarden"\n'
  [[ "$1" == default ]] || printf 'profile = "%s"\n' "$1"
  printf 'collection = "C-%s"\n' "${4:-}"
  [[ -z "${2:-}" ]] || printf 'cache_ttl = "%s"\n' "$2"
  [[ -z "${3:-}" ]] || printf 'max_cache_ttl = "%s"\n' "$3"
}

# The arguments of every bw call (the value must never be there)
plugin_argv() { grep -v '^profile=' "$BWLOG" 2>/dev/null || true; }

# How item mv shows a reference's change: the provider is what changes (the value names no vault)
test_change() {
  printf '%s: %s -> %s: %s\n' "$(test_prov roteoh "$1")" "$(test_ref "$1" "$3" "${4:-}")" \
    "$(test_prov roteoh "$2")" "$(test_ref "$2" "${5:-$3}" "${4:-}")"
}

# An item keeps its id across a move (bw edit item-collections); a reference reaches a vault only
# through a declared vault's provider
TEST_MOVE_NEW_ID=false TEST_REF_UNDECLARED=false

# vsm's tests that hold only for a type whose reference names its vault, one provider per account,
# a stamp, or private vaults by kind: left out of the nested run (tests/vsm-plugin.bats has
# bitwarden's own)
PLUGIN_SKIP_TAGS='!vsm:account-provider,!vsm:stamp,!vsm:private-by-kind,!vsm:ref-by-any-provider,!vsm:ref-undeclared'

# The type's own keys of a declared vault, as vaults.yml lines (vsm vault record writes them):
# test_vault_keys <account id> <vault>
test_vault_keys() { printf '  collection: C-%s\n' "$2"; }
