# Least privilege for the pinned SeaweedFS OpenBao Transit KMS provider.
# SeaweedFS calls DescribeKey (read metadata), encrypt and decrypt for this key only.
# Do not add sys, policy-write, key-create, key-delete or root capabilities.
path "transit/keys/dental-medical-files" {
  capabilities = ["read"]
}

path "transit/encrypt/dental-medical-files" {
  capabilities = ["update"]
}

path "transit/decrypt/dental-medical-files" {
  capabilities = ["update"]
}
