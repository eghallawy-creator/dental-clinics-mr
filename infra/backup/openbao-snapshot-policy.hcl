# Dedicated backup identity. It can read Raft snapshots but cannot modify
# OpenBao secrets, policies, auth methods, keys, or cluster configuration.
path "sys/storage/raft/snapshot" {
  capabilities = ["read"]
}

# Revoke only the token used by this backup job as soon as the snapshot finishes.
path "auth/token/revoke-self" {
  capabilities = ["update"]
}
