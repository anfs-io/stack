# OpenBao's listener for the first start, before its certificate exists: loopback inside the
# container alone, never published, plain (Raft needs a TCP listener's cluster address to come
# up; the socket listener has none). openbao-pcm uses it to self-initialize and issue the
# certificate, then restarts the server with tls.hcl instead.

listener "tcp" {
  address         = "127.0.0.1:8202"
  cluster_address = "127.0.0.1:8201"
  tls_disable     = true
}
