# The 1password plugin under vsm's suites (stack/vsm's tests/helper.bash; VSM_TEST_PLUGIN=<this
# file>): the plugin linked as ppm would, and `op` a stub serving the backend files vsm's helper
# writes (accounts.tsv, vaults/<id>.tsv), shaped like op 2.39's JSON:
#   op account list          [{url, email, user_uuid, account_uuid}]
#   op account get           {id, name, domain, type: BUSINESS|TEAM|INDIVIDUAL|FAMILY, state, created_at}
#   op vault list            [{id, name, content_version, created_at, updated_at, items}]
#   op vault get <v>|-       {id, name, description (when there is one), attribute_version,
#                             content_version, items, type: PERSONAL|EVERYONE|USER_CREATED, ...}
#                            (-: one object per vault of the array on stdin, a stream)
#   op vault create, edit    the vault's object; edit prints nothing
# Each call is logged to $OPLOG: its argv, then whether OP_SERVICE_ACCOUNT_TOKEN reached it.

OP_PKG=$(cd "${BASH_SOURCE[0]%/*}/.." && pwd -P)

PT=1password

plugin_setup() {
  ln -s "$OP_PKG/home/.local/lib/vsm.d/op" "$HOME/.local/lib/vsm.d/op"
  export OPLOG="$BATS_TEST_TMPDIR/op.log"
  : > "$OPLOG"
  cat > "$STUB/op" <<'EOF'
#!/usr/bin/env bash
B=${VSM_TEST_BACKEND:?}
{ printf 'op'; printf ' %s' "$@"; printf '\n'; echo "token=${OP_SERVICE_ACCOUNT_TOKEN:+set}"; } >> "$OPLOG"
account="" desc="" words=()
while (( $# )); do
  case $1 in
    --account) account=$2; shift 2 ;;
    --format) shift 2 ;;
    --description) desc=$2; shift 2 ;;
    --*) shift ;;
    *) words+=("$1"); shift ;;
  esac
done
vf="$B/vaults/$account.tsv"
need_account() { [[ -n "$account" ]] || { echo '[ERROR] no account: sign in or pass --account' >&2; exit 1; }; }
known_account() { awk -F'\t' -v id="$account" '$1 == id { f = 1 } END { exit !f }' "$B/accounts.tsv" 2>/dev/null ||
  { echo "[ERROR] no account found for filter $account" >&2; exit 1; }; }
vault_json() {   # the vault's object, from its line
  awk -F'\t' -v n="$1" '$1 == n' "$vf" 2>/dev/null | head -1 |
    jq -R 'split("\t") | {id: ("V-" + .[0]), name: .[0]} + (if (.[1] // "") != "" then {description: .[1]} else {} end)
      + {attribute_version: 1, content_version: 3, items: 0,
         type: ({"private": "PERSONAL", "shared": "EVERYONE"}[.[2] // ""] // "USER_CREATED"),
         created_at: "2026-01-01T00:00:00Z", updated_at: "2026-01-01T00:00:00Z"}'
}
has_vault() { [[ -f "$vf" ]] && awk -F'\t' -v n="$1" '$1 == n { f = 1 } END { exit !f }' "$vf"; }
case "${words[0]:-} ${words[1]:-}" in
  "account list")
    [[ ! -e "$B/down-accounts" ]] || { echo '[ERROR] the app is locked' >&2; exit 1; }
    jq -Rn '[inputs | split("\t") | {url: .[1], email: .[2], user_uuid: ("U" + .[0]), account_uuid: .[0]}]' \
      < <(cat "$B/accounts.tsv" 2>/dev/null) ;;
  "account get")
    need_account; known_account
    [[ ! -e "$B/down-info" ]] || { echo '[ERROR] authorization timeout' >&2; exit 1; }
    awk -F'\t' -v id="$account" '$1 == id' "$B/accounts.tsv" | head -1 |
      jq -R 'split("\t") | {id: .[0], name: (.[1] | split(".")[0]), domain: .[1],
        type: ({"business": "BUSINESS", "teams": "TEAM", "individual": "INDIVIDUAL", "families": "FAMILY"}[.[3]] // "UNKNOWN"),
        state: "ACTIVE", created_at: "2020-01-01T00:00:00Z"}' ;;
  "vault list")
    need_account; known_account
    [[ ! -e "$B/down-vaults" ]] || { echo '[ERROR] the app is locked' >&2; exit 1; }
    jq -Rn '[inputs | split("\t") | {id: ("V-" + .[0]), name: .[0], content_version: 3,
      created_at: "2026-01-01T00:00:00Z", updated_at: "2026-01-01T00:00:00Z", items: 0}]' < <(cat "$vf" 2>/dev/null) ;;
  "vault get")
    need_account; known_account
    if [[ "${words[2]:-}" == - ]]; then
      jq -r '.[].name' | while IFS= read -r n; do vault_json "$n"; done
    else
      has_vault "${words[2]:-}" || { echo "[ERROR] \"${words[2]:-}\" isn't a vault in this account. Specify the vault with its ID or name." >&2; exit 1; }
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
    has_vault "${words[2]}" || { echo "[ERROR] \"${words[2]}\" isn't a vault in this account." >&2; exit 1; }
    awk -F'\t' -v OFS='\t' -v n="${words[2]}" -v d="$desc" '$1 == n { $2 = d } { print }' "$vf" > "$vf.new" &&
      mv "$vf.new" "$vf" ;;
  *) echo "[ERROR] the op stub does not know: ${words[*]}" >&2; exit 2 ;;
esac
EOF
  chmod +x "$STUB/op"
}

test_ref() { printf 'op://%s/%s/credential\n' "$1" "$2"; }

provider_lines() { printf 'type = "1password"\naccount = "%s"\n' "$1"; }
