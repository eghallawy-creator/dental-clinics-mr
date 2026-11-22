# Dedicated backup identity. It can read Raft snapshots but cannot modify
# OpenBao secrets, policies, auth methods, keys, or cluster configuration.
path "sys/storage/raft/snapshot" {
  capabilities = ["read"]
}
