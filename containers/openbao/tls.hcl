# OpenBao's TLS listener, the one published (compose.yml: OPENBAO_LISTEN:OPENBAO_PORT). Its
# certificate is issued by OpenBao's own PKI (pki/roles/listener) and kept in /openbao/state/tls;
# openbao-pcm reissues it before it expires or when OPENBAO_TLS_SANS changes, and reloads it
# (SIGHUP). Clients trust /openbao/state/tls/ca.pem (BAO_CACERT).

listener "tcp" {
  address         = "0.0.0.0:8200"
  cluster_address = "0.0.0.0:8201"
  tls_cert_file   = "/openbao/state/tls/server.pem"
  tls_key_file    = "/openbao/state/tls/server-key.pem"
  tls_min_version = "tls12"
}
