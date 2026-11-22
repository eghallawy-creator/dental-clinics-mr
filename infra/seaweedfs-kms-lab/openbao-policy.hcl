# Least privilege for SeaweedFS 4.54 OpenBao Transit KMS provider.
# The provider performs DescribeKey at transit/keys/<key>, plus encrypt/decrypt.
path "transit/keys/dental-medical-files" {
  capabilities = ["read"]
}

path "transit/encrypt/dental-medical-files" {
  capabilities = ["update"]
}

path "transit/decrypt/dental-medical-files" {
  capabilities = ["update"]
}
