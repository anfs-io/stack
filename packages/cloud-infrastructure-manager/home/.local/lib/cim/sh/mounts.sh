# cim: the NAS's shares as the hosts layer mounts them. A host declares its NFS mounts in
# hosts.yml, each mount point naming a share of a truenas entry in services.yml:
#
#   node2:
#     nfs_mounts:
#       /mnt/nas/snapshots: nas/snapshots     # <truenas entry>/<share>; or <server>:/<export>
#
# The hosts layer's nfs_mounts role (roles/nfs_mounts) mounts each, NFSv4 (nfs-common, rpcbind
# masked). What a share is there (cim_nfs_shares_json, passed to every play as cim_nfs_shares):
# its server (the entry's storage_address, else its address, a host's name made its target_ip)
# and its export (/mnt/<pool>/<share>), for every share of every truenas entry (the default
# shares, backups and iso, when the entry names none).
# Sourced by cim.sh; functions only.

# Every truenas entry's shares, as JSON ({} when none): {"<entry>/<share>": {"server", "export"}}
cim_nfs_shares_json() {
  local file
  file="$(cim_layer_file services)"
  if [[ ! -f "$file" ]] || ! yq '.' "$file" >/dev/null 2>&1; then
    echo '{}'
    return 0
  fi
  HOSTS="$SITE_INV/hosts.yml" yq -o=json -I=0 '
    (load(strenv(HOSTS)).all.hosts // {}) as $h
    | [(. // {}) | to_entries | .[] | select(.value | tag == "!!map") | select(.value.kind == "truenas")
       | .key as $n | .value as $e
       | (($e.storage_address // "") | tostring) as $sa
       | (($e.address // "") | tostring) as $a
       | (($sa | select(. != "")) // ($h[$a].target_ip // $a)) as $server
       | ($e.shares // {"backups": {}, "iso": {}}) | to_entries | .[]
       | {"key": $n + "/" + .key, "value": {"server": $server, "export": "/mnt/" + ($e.pool.name // "") + "/" + .key}}]
    | from_entries' "$file"
}

# What of the shares a host's apply converges it to (its fingerprint's part): the shares it
# mounts, resolved; "-" when it declares no nfs_mounts
cim_nfs_mounts_host_fp() {
  local mounts
  mounts="$(H="$1" yq -o=json -I=0 '.all.hosts[strenv(H)].nfs_mounts // {}' "$SITE_INV/hosts.yml" 2>/dev/null)" || mounts='{}'
  [[ "$mounts" != '{}' ]] || { echo -; return 0; }
  M="$mounts" yq -p=json -o=json -I=0 '. as $s | strenv(M) | from_json | to_entries | map({"key": .key, "value": ($s[.value] // .value)}) | from_entries' \
    <<< "$(cim_nfs_shares_json)"
}

# Write the shares for a play ({"cim_nfs_shares": ...}, ansible-playbook -e @<file>) and print its
# path: $SITE_STATE/nfs-shares.json (a plan's in the cache: cim_scratch), made again for every run
cim_nfs_shares_vars() {
  local d f
  d="$(cim_scratch)" f="$d/nfs-shares.json"
  mkdir -p "$d"
  cim_nfs_shares_json | yq -p=json -o=json -I=2 '{"cim_nfs_shares": .}' > "$f.new"
  mv "$f.new" "$f"
  printf '%s\n' "$f"
}
