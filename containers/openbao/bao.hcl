# OpenBao's configuration for pcm: single-node Raft, the static seal, a unix socket listener,
# and self-initialization. The TLS listener is tls.hcl, added once its certificate exists
# (openbao-pcm, which runs the server). Paths are the container's (compose.yml mounts them):
#
#   /openbao/raft     the Raft data                     ${PCM_VOLUMES_HOME}/openbao/raft
#   /openbao/state    seal.key, root-token, snapshot-token, tls/ (0700, the files 0600)
#   /openbao/audit    the file audit device's log, rotated daily
#   /openbao/run      bao.sock, the listener the sidecar and the healthcheck use

ui            = false
log_level     = "info"
api_addr      = "https://127.0.0.1:8200"
cluster_addr  = "https://127.0.0.1:8201"

storage "raft" {
  path    = "/openbao/raft"
  node_id = "openbao"
}

# The static seal: a 32-byte key (hex) made on the first start, so nobody unseals after a
# restart. Losing it loses the data: keep a copy off the host (README.md, "The seal key").
seal "static" {
  current_key_id = "pcm-1"
  current_key    = "file:///openbao/state/seal.key"
}

# Inside the container and the pod only (its directory is mounted into the sidecar): no TLS,
# the socket 0600
listener "unix" {
  address     = "/openbao/run/bao.sock"
  socket_mode = "0600"
  tls_disable = true
}

# The file audit device, declared (OpenBao enables it at every start and SIGHUP; the API cannot
# create one). Fail closed: with no audit device able to write, OpenBao refuses requests
audit "file" "file" {
  description = "every request and response, secrets HMAC'd"
  options {
    file_path = "/openbao/audit/audit.log"
    mode      = "0600"
  }
}

# Self-initialization: runs once, on the first start against empty storage, as a root token
# OpenBao revokes afterwards. Two tokens of ours outlive it, their IDs made by openbao-pcm before
# the start (/openbao/state, 0600): pcm-root (policy root, the operator's) and pcm-snapshots
# (policy snapshot, the sidecar's).

initialize "mounts" {
  request "machine" {
    operation = "update"
    path      = "sys/mounts/machine"
    data = {
      type        = "kv"
      description = "machine secrets (cim, ctm)"
      options     = { version = "2" }
    }
  }
  request "transit" {
    operation = "update"
    path      = "sys/mounts/transit"
    data = {
      type        = "transit"
      description = "encryption keys (tofu state)"
    }
  }
  request "pki" {
    operation = "update"
    path      = "sys/mounts/pki"
    data = {
      type        = "pki"
      description = "the listener's certificate"
      config      = { max_lease_ttl = "87600h" }
    }
  }
  request "approle" {
    operation = "update"
    path      = "sys/auth/approle"
    data = {
      type        = "approle"
      description = "one role per tool"
    }
  }
}

initialize "pki" {
  request "root" {
    operation = "update"
    path      = "pki/root/generate/internal"
    data = {
      common_name = "OpenBao pcm CA"
      issuer_name = "pcm"
      key_type    = "ec"
      key_bits    = 256
      ttl         = "87600h"
    }
  }
  request "listener-role" {
    operation = "update"
    path      = "pki/roles/listener"
    data = {
      allow_any_name    = true
      allow_ip_sans     = true
      allow_localhost   = true
      enforce_hostnames = false
      server_flag       = true
      client_flag       = false
      key_type          = "ec"
      key_bits          = 256
      max_ttl           = "8760h"
      no_store          = true
    }
  }
}

initialize "policies" {
  request "cim" {
    operation = "update"
    path      = "sys/policies/acl/cim"
    data = {
      policy = <<-EOT
        path "machine/data/cim/*"     { capabilities = ["create", "read", "update", "patch", "delete", "list"] }
        path "machine/metadata/cim/*" { capabilities = ["read", "list", "delete"] }
        path "transit/keys/cim-*"     { capabilities = ["create", "read", "update"] }
        path "transit/encrypt/cim-*"  { capabilities = ["update"] }
        path "transit/decrypt/cim-*"  { capabilities = ["update"] }
        path "transit/datakey/*/cim-*" { capabilities = ["update"] }
      EOT
    }
  }
  request "ctm" {
    operation = "update"
    path      = "sys/policies/acl/ctm"
    data = {
      policy = <<-EOT
        path "machine/data/ctm/*"     { capabilities = ["create", "read", "update", "patch", "delete", "list"] }
        path "machine/metadata/ctm/*" { capabilities = ["read", "list", "delete"] }
        path "transit/keys/ctm-*"     { capabilities = ["create", "read", "update"] }
        path "transit/encrypt/ctm-*"  { capabilities = ["update"] }
        path "transit/decrypt/ctm-*"  { capabilities = ["update"] }
        path "transit/datakey/*/ctm-*" { capabilities = ["update"] }
      EOT
    }
  }
  request "snapshot" {
    operation = "update"
    path      = "sys/policies/acl/snapshot"
    data = {
      policy = <<-EOT
        path "sys/storage/raft/snapshot" { capabilities = ["read"] }
      EOT
    }
  }
}

# One AppRole per tool, short-lived tokens. A secret_id is issued per host with its cidr_list
# (bound to the site host's address) when a tool is wired to Bao (anfs-avta slice 2)
initialize "approles" {
  request "cim" {
    operation = "update"
    path      = "auth/approle/role/cim"
    data = {
      token_policies = ["cim"]
      token_ttl      = "20m"
      token_max_ttl  = "1h"
      secret_id_ttl  = "0"
    }
  }
  request "ctm" {
    operation = "update"
    path      = "auth/approle/role/ctm"
    data = {
      token_policies = ["ctm"]
      token_ttl      = "20m"
      token_max_ttl  = "1h"
      secret_id_ttl  = "0"
    }
  }
}

initialize "tokens" {
  # The operator's: policy root, an orphan (it outlives self-init's own root token)
  request "root" {
    operation = "update"
    path      = "auth/token/create"
    data = {
      id           = { eval_source = "file", eval_type = "string", path = "/openbao/state/root-token" }
      policies     = ["root"]
      no_parent    = true
      display_name = "pcm-root"
    }
  }
  # The snapshot sidecar's: renewed by each of its rounds (period), raft snapshots alone
  request "snapshots" {
    operation = "update"
    path      = "auth/token/create"
    data = {
      id           = { eval_source = "file", eval_type = "string", path = "/openbao/state/snapshot-token" }
      policies     = ["snapshot"]
      no_parent    = true
      period       = "168h"
      display_name = "pcm-snapshots"
    }
  }
}

# What the restore drill reads back (openbao-pcm drill): a restored store has it
initialize "canary" {
  request "write" {
    operation = "update"
    path      = "machine/data/pcm/canary"
    data = {
      data = { written_by = "self-init" }
    }
  }
}
