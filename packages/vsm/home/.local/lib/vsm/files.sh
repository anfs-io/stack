#!/usr/bin/env bash
# vsm's two files, ~/.config/vsm/accounts.yml and vaults.yml: read, checked, written.
#
# Both are lists of maps, linked from the person's source (<source>/packages/vsm/home/.config/
# vsm/). A missing file is an empty list. Every key is checked on read: an unknown key, a missing
# or malformed value, a duplicate, each an error naming the file and the line. A vault naming an
# account accounts.yml does not have is a warning, and the vault's status is `unknown account`.
#
# What is read is left in arrays, one index per entry:
#   accounts: VSM_A_NAME VSM_A_TYPE VSM_A_ID VSM_A_URL VSM_A_REMOTE VSM_A_DEFAULT VSM_A_LINE
#   vaults:   VSM_V_NAME VSM_V_ACCOUNT (as written) VSM_V_ACC (the account's index; -1: none)
#             VSM_V_KIND VSM_V_PURPOSE VSM_V_EXTRA (the type's own keys, "k=v" per line) VSM_V_LINE

VSM_ACCOUNT_KEYS="name type id url remote default"
VSM_VAULT_KEYS="name account kind purpose"
VSM_KINDS="user space"
VSM_PURPOSES="dev ops"
# A short name: the fnox provider's name and --account's value
VSM_NAME_RE='^[a-z0-9][a-z0-9_-]*$'

VSM_A_NAME=() VSM_A_TYPE=() VSM_A_ID=() VSM_A_URL=() VSM_A_REMOTE=() VSM_A_DEFAULT=() VSM_A_LINE=()
VSM_V_NAME=() VSM_V_ACCOUNT=() VSM_V_ACC=() VSM_V_KIND=() VSM_V_PURPOSE=() VSM_V_EXTRA=() VSM_V_LINE=()

vsm_accounts_file() { REPLY="$VSM_CONFIG_HOME/accounts.yml"; }
vsm_vaults_file() { REPLY="$VSM_CONFIG_HOME/vaults.yml"; }

# yq's line numbers leave out the comments and blank lines before a file's first node: the
# number of those lines, into REPLY, to add back
_vsm_line_offset() {
  local line n=0
  REPLY=0
  while IFS= read -r line || [[ -n "$line" ]]; do
    case "$line" in
      ''|'#'*|'---'|'--- '*) n=$((n + 1)) ;;
      *) [[ "$line" =~ ^[[:space:]]*(#.*)?$ ]] && { n=$((n + 1)); continue; }; break ;;
    esac
  done < "$1"
  REPLY=$n
}

# The file's entries as rows, into _VSM_ROWS: "<index>\t<line>\t<key>\t<yaml type>\t<value>",
# one per entry (key empty: the entry itself) and one per key of a map. Stops on a file that is
# not YAML or not a list.
_vsm_yaml_rows() {
  local file="$1" shown top out off
  shown=$(anfs_display "$file")
  _VSM_ROWS=()
  [[ -f "$file" ]] || return 0
  top=$(yq 'type' "$file" 2>&1) || anfs_die "$shown: not YAML: ${top##*: }"
  case "$top" in
    '!!null') return 0 ;;
    '!!seq') ;;
    *) anfs_die "$shown:1: not a list of entries" ;;
  esac
  out=$(yq -r '(.[] | [(path|.[0]), line, "", type, ""] | @tsv),
    (.[] | (path|.[0]) as $i | . as $e | select(type == "!!map") | keys | .[] |
      [$i, line, ., ($e[.] | type), ($e[.] | select(type != "!!seq" and type != "!!map") | tostring) // ""] | @tsv)' "$file") ||
    anfs_die "$shown: could not be read"
  _vsm_line_offset "$file"; off=$REPLY
  local i l k t v
  while vsm_tsv i l k t v; do
    [[ -n "$i" ]] || continue
    _VSM_ROWS+=("$i"$'\t'"$((l + off))"$'\t'"$k"$'\t'"$t"$'\t'"$v")
  done <<< "$out"
}

# One error, kept for the report: <file>:<line>: <message>
_vsm_err() { _VSM_ERRS+=("$1:$2: $3"); }

# Stop with every error said
_vsm_errs_report() {
  (( ${#_VSM_ERRS[@]} )) || return 0
  local e
  for e in "${_VSM_ERRS[@]}"; do anfs_warn "$e"; done
  anfs_die "fix the file (stack/vsm's README has its keys)"
}

# True for a word in a space-separated list
_vsm_in() { [[ " $2 " == *" $1 "* ]]; }

# Read accounts.yml into the VSM_A_* arrays
vsm_accounts_read() {
  local file shown row i l k t v n=-1 j
  vsm_accounts_file; file=$REPLY
  shown=$(anfs_display "$file")
  VSM_A_NAME=() VSM_A_TYPE=() VSM_A_ID=() VSM_A_URL=() VSM_A_REMOTE=() VSM_A_DEFAULT=() VSM_A_LINE=()
  _VSM_ERRS=()
  _vsm_yaml_rows "$file"
  local -A have=()
  for row in "${_VSM_ROWS[@]}"; do
    vsm_tsv i l k t v <<< "$row"
    if [[ -z "$k" ]]; then
      VSM_A_LINE[i]=$l
      VSM_A_NAME[i]="" VSM_A_TYPE[i]="" VSM_A_ID[i]="" VSM_A_URL[i]="" VSM_A_REMOTE[i]=false VSM_A_DEFAULT[i]=false
      [[ "$t" == '!!map' ]] || _vsm_err "$shown" "$l" "an account is a map of keys ($VSM_ACCOUNT_KEYS)"
      continue
    fi
    if ! _vsm_in "$k" "$VSM_ACCOUNT_KEYS"; then
      _vsm_err "$shown" "$l" "unknown key '$k' (an account has: $VSM_ACCOUNT_KEYS)"
      continue
    fi
    case "$k" in
      remote|default)
        if [[ "$t" != '!!bool' ]]; then _vsm_err "$shown" "$l" "$k is true or false"; continue; fi ;;
      *)
        if [[ "$t" == '!!seq' || "$t" == '!!map' || "$t" == '!!null' || -z "$v" ]]; then
          _vsm_err "$shown" "$l" "$k needs a value"; continue
        fi ;;
    esac
    case "$k" in
      name) VSM_A_NAME[i]=$v ;;
      type) VSM_A_TYPE[i]=$v ;;
      id) VSM_A_ID[i]=$v ;;
      url) VSM_A_URL[i]=$v ;;
      remote) VSM_A_REMOTE[i]=$v ;;
      default) VSM_A_DEFAULT[i]=$v ;;
    esac
  done
  local defaults=""
  for (( j = 0; j < ${#VSM_A_LINE[@]}; j++ )); do
    l=${VSM_A_LINE[j]}
    if [[ -z "${VSM_A_NAME[j]}" ]]; then
      _vsm_err "$shown" "$l" "an account needs a name"
    elif [[ ! "${VSM_A_NAME[j]}" =~ $VSM_NAME_RE ]]; then
      _vsm_err "$shown" "$l" "name '${VSM_A_NAME[j]}': lower case letters, digits, - and _"
    elif [[ -n "${have[${VSM_A_NAME[j]}]:-}" ]]; then
      _vsm_err "$shown" "$l" "name '${VSM_A_NAME[j]}' is also the account at line ${have[${VSM_A_NAME[j]}]}"
    else
      have[${VSM_A_NAME[j]}]=$l
    fi
    [[ -n "${VSM_A_TYPE[j]}" ]] || _vsm_err "$shown" "$l" "account ${VSM_A_NAME[j]:-#$((j + 1))} needs a type (the plugin: 1password, ...)"
    [[ -n "${VSM_A_ID[j]}" ]] || _vsm_err "$shown" "$l" "account ${VSM_A_NAME[j]:-#$((j + 1))} needs an id (what the backend calls it)"
    [[ "${VSM_A_DEFAULT[j]}" != true ]] || defaults+=" ${VSM_A_NAME[j]}"
  done
  # shellcheck disable=SC2086
  set -- $defaults
  (( $# <= 1 )) || _vsm_err "$shown" 1 "only one account is the default (default: true on$defaults)"
  _vsm_errs_report
}

# The index of the account named <name>, into REPLY; 1 when there is none
vsm_account_index() {
  local j
  for (( j = 0; j < ${#VSM_A_NAME[@]}; j++ )); do
    [[ "${VSM_A_NAME[j]}" == "$1" ]] && { REPLY=$j; return 0; }
  done
  return 1
}

# The account an entry or a command means when none is named, into REPLY: the only account, else
# the default; 1 when neither
vsm_account_implicit() {
  local j
  if (( ${#VSM_A_NAME[@]} == 1 )); then REPLY=0; return 0; fi
  for (( j = 0; j < ${#VSM_A_NAME[@]}; j++ )); do
    [[ "${VSM_A_DEFAULT[j]}" == true ]] && { REPLY=$j; return 0; }
  done
  return 1
}

# Read vaults.yml into the VSM_V_* arrays (accounts.yml first: a vault names an account)
vsm_vaults_read() {
  local file shown row i l k t v j a type keys
  vsm_vaults_file; file=$REPLY
  shown=$(anfs_display "$file")
  VSM_V_NAME=() VSM_V_ACCOUNT=() VSM_V_ACC=() VSM_V_KIND=() VSM_V_PURPOSE=() VSM_V_EXTRA=() VSM_V_LINE=()
  _VSM_ERRS=()
  _vsm_yaml_rows "$file"
  local -A seen=()
  local -a keyline=()
  for row in "${_VSM_ROWS[@]}"; do
    vsm_tsv i l k t v <<< "$row"
    if [[ -z "$k" ]]; then
      VSM_V_LINE[i]=$l
      VSM_V_NAME[i]="" VSM_V_ACCOUNT[i]="" VSM_V_KIND[i]="" VSM_V_PURPOSE[i]="" VSM_V_EXTRA[i]="" VSM_V_ACC[i]=-1
      keyline[i]=""
      [[ "$t" == '!!map' ]] || _vsm_err "$shown" "$l" "a vault is a map of keys ($VSM_VAULT_KEYS, and its type's own)"
      continue
    fi
    if [[ "$t" == '!!seq' || "$t" == '!!map' || "$t" == '!!null' || -z "$v" ]]; then
      _vsm_err "$shown" "$l" "$k needs a value"; continue
    fi
    case "$k" in
      name) VSM_V_NAME[i]=$v ;;
      account) VSM_V_ACCOUNT[i]=$v ;;
      kind)
        _vsm_in "$v" "$VSM_KINDS" || _vsm_err "$shown" "$l" "kind '$v': one of $VSM_KINDS"
        VSM_V_KIND[i]=$v ;;
      purpose)
        _vsm_in "$v" "$VSM_PURPOSES" || _vsm_err "$shown" "$l" "purpose '$v': one of $VSM_PURPOSES"
        VSM_V_PURPOSE[i]=$v ;;
      *)
        VSM_V_EXTRA[i]+="$k=$v"$'\n'
        keyline[i]+="$k=$l " ;;
    esac
  done
  for (( j = 0; j < ${#VSM_V_LINE[@]}; j++ )); do
    l=${VSM_V_LINE[j]}
    [[ -n "${VSM_V_NAME[j]}" ]] || _vsm_err "$shown" "$l" "a vault needs a name"
    [[ -n "${VSM_V_KIND[j]}" ]] || _vsm_err "$shown" "$l" "vault ${VSM_V_NAME[j]:-#$((j + 1))} needs a kind ($VSM_KINDS)"
    [[ -n "${VSM_V_PURPOSE[j]}" ]] || _vsm_err "$shown" "$l" "vault ${VSM_V_NAME[j]:-#$((j + 1))} needs a purpose ($VSM_PURPOSES)"
    # The account: as named, else the implicit one
    if [[ -n "${VSM_V_ACCOUNT[j]}" ]]; then
      if vsm_account_index "${VSM_V_ACCOUNT[j]}"; then
        VSM_V_ACC[j]=$REPLY
      else
        anfs_warn "$shown:$l: vault ${VSM_V_NAME[j]} names account ${VSM_V_ACCOUNT[j]}, which accounts.yml does not have"
      fi
    elif vsm_account_implicit; then
      VSM_V_ACC[j]=$REPLY
    fi
    # The type's own keys: what its plugin declares (vault_keys), checked once it is loaded
    # (no account, or no plugin for its type: not checked, the vault's status says why)
    a=${VSM_V_ACC[j]}
    if [[ -n "${keyline[j]}" ]] && (( a >= 0 )) && vsm_has_type "${VSM_A_TYPE[a]}"; then
      type=${VSM_A_TYPE[a]}
      keys=""
      ! vsm_defines "$type" vault_keys || keys=$(vsm_call "$type" vault_keys | tr '\n' ' ')
      local kl
      for kl in ${keyline[j]}; do
        _vsm_in "${kl%%=*}" "$keys" ||
          _vsm_err "$shown" "${kl#*=}" "unknown key '${kl%%=*}' (a vault has: $VSM_VAULT_KEYS${keys:+; type $type adds: $keys})"
      done
    fi
    if [[ -n "${VSM_V_NAME[j]}" ]]; then
      local key="${VSM_V_ACC[j]}/${VSM_V_NAME[j]}"
      if [[ -n "${seen[$key]:-}" ]]; then
        _vsm_err "$shown" "$l" "vault ${VSM_V_NAME[j]} of the same account is also at line ${seen[$key]}"
      else
        seen[$key]=$l
      fi
    fi
  done
  _vsm_errs_report
}

# The stamp a vault carries where its backend shows one (decision 8): "anfs: <kind>, <purpose>"
vsm_stamp_of() {
  REPLY="anfs: ${VSM_V_KIND[$1]}, ${VSM_V_PURPOSE[$1]}"
}

# --- Writing ------------------------------------------------------------------------------------
# Always into the source's checkout (vsm_source), never ~/.config (a link). yq -i keeps the
# file's comments and order.

# Append an account. Usage: vsm_accounts_add <file> <name> <type> <id> <url> <remote>
vsm_accounts_add() {
  VSM_W_NAME=$2 VSM_W_TYPE=$3 VSM_W_ID=$4 VSM_W_URL=$5 VSM_W_REMOTE=$6 \
    yq -i '. += [{"name": strenv(VSM_W_NAME), "type": strenv(VSM_W_TYPE), "id": strenv(VSM_W_ID),
                  "url": strenv(VSM_W_URL), "remote": (strenv(VSM_W_REMOTE) == "true")}] |
           del(.[] | select(.url == "") | .url)' "$1"
}

# Make <name> the one default account. Usage: vsm_accounts_default <file> <name>
vsm_accounts_default() {
  VSM_W_NAME=$2 yq -i '(.[] | select(.name == strenv(VSM_W_NAME))).default = true |
    del(.[] | select(.name != strenv(VSM_W_NAME)) | .default)' "$1"
}

# Append a vault. Usage: vsm_vaults_add <file> <name> <account> <kind> <purpose>
vsm_vaults_add() {
  VSM_W_NAME=$2 VSM_W_ACCOUNT=$3 VSM_W_KIND=$4 VSM_W_PURPOSE=$5 \
    yq -i '. += [{"name": strenv(VSM_W_NAME), "account": strenv(VSM_W_ACCOUNT),
                  "kind": strenv(VSM_W_KIND), "purpose": strenv(VSM_W_PURPOSE)}]' "$1"
}
