# cim: IPv4 arithmetic in bash (no ipcalc), for a site's networks. Sourced by cim.sh; functions only.
# Addresses are dotted quads; a network is a CIDR (172.31.1.0/24).

# <dotted quad> -> integer, into REPLY; 1 when it is not an address
cim_ip2int() {
  local a b c d
  [[ "$1" =~ ^([0-9]{1,3})\.([0-9]{1,3})\.([0-9]{1,3})\.([0-9]{1,3})$ ]] || return 1
  a=${BASH_REMATCH[1]} b=${BASH_REMATCH[2]} c=${BASH_REMATCH[3]} d=${BASH_REMATCH[4]}
  (( a <= 255 && b <= 255 && c <= 255 && d <= 255 )) || return 1
  REPLY=$(( (a << 24) | (b << 16) | (c << 8) | d ))
}

# integer -> dotted quad, printed
cim_int2ip() {
  printf '%d.%d.%d.%d\n' $(( ($1 >> 24) & 255 )) $(( ($1 >> 16) & 255 )) $(( ($1 >> 8) & 255 )) $(( $1 & 255 ))
}

# A CIDR's network and broadcast as integers: CIDR_NET, CIDR_BCAST, CIDR_PREFIX; 1 when it is not one
cim_cidr() {
  local addr prefix mask
  [[ "$1" == */* ]] || return 1
  addr="${1%/*}" prefix="${1#*/}"
  [[ "$prefix" =~ ^[0-9]+$ ]] && (( prefix <= 32 )) || return 1
  cim_ip2int "$addr" || return 1
  mask=$(( prefix == 0 ? 0 : (0xFFFFFFFF << (32 - prefix)) & 0xFFFFFFFF ))
  CIDR_NET=$(( REPLY & mask )) CIDR_BCAST=$(( (REPLY & mask) | (~mask & 0xFFFFFFFF) )) CIDR_PREFIX=$prefix
}

# True when <ip> is in <cidr>
cim_cidr_contains() {
  cim_cidr "$2" || return 1
  cim_ip2int "$1" || return 1
  (( REPLY >= CIDR_NET && REPLY <= CIDR_BCAST ))
}

# The address <offset> into <cidr>'s network, printed (172.31.1.0/24 103 -> 172.31.1.103)
cim_cidr_host() {
  cim_cidr "$1" || return 1
  cim_int2ip $(( CIDR_NET + $2 ))
}

# <cidr> normalised to its network (172.31.1.11/24 -> 172.31.1.0/24), printed
cim_cidr_network() {
  cim_cidr "$1" || return 1
  printf '%s/%s\n' "$(cim_int2ip "$CIDR_NET")" "$CIDR_PREFIX"
}
