# Existing EC2 key pair

By default, every deployment creates its own SSH key and EC2 key pair. To use an
EC2 key pair that already exists instead:

1. Set its name in `config.yml`:
   ```yaml
   ssh_key_pair: "mykey"
   ```
   The key pair must exist in `infra_region`.
2. Copy its private key here as `key_pair/<name>.pem`, for example `key_pair/mykey.pem`.

The instances launch with that key pair, and Ansible, the generated SSH config and
`./start.sh ssh` use this private key. Teardown never deletes the key pair.

Everything in this folder except this README is git-ignored.
