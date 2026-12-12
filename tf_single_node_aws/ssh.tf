# Copyright 2026 Cloudera, Inc.
#
# Licensed under the Apache License, Version 2.0 (the "License");
# you may not use this file except in compliance with the License.
# You may obtain a copy of the License at
#
#     https://www.apache.org/licenses/LICENSE-2.0
#
# Unless required by applicable law or agreed to in writing, software
# distributed under the License is distributed on an "AS IS" BASIS,
# WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
# See the License for the specific language governing permissions and
# limitations under the License.

# ------- SSH Key Pair -------

locals {
  # ssh_key_pair_name: launch with an existing EC2 key pair (its private key in ssh_private_key_file)
  use_existing_keypair = var.ssh_key_pair_name != null
  create_keypair       = !local.use_existing_keypair && var.ssh_private_key_file == null
  key_name             = local.use_existing_keypair ? data.aws_key_pair.existing[0].key_name : aws_key_pair.single_node[0].key_name

  private_key_file = local.create_keypair ? abspath(local_sensitive_file.pem_file[0].filename) : abspath(pathexpand(var.ssh_private_key_file))
}

resource "tls_private_key" "generated_private_key" {
  count     = local.create_keypair ? 1 : 0
  algorithm = "RSA"
  rsa_bits  = 4096
}

resource "local_sensitive_file" "pem_file" {
  count                = local.create_keypair ? 1 : 0
  filename             = "../${var.prefix}-ssh-key.pem"
  file_permission      = "600"
  directory_permission = "700"
  content              = tls_private_key.generated_private_key[0].private_key_pem
}

data "tls_public_key" "selected" {
  count               = local.use_existing_keypair ? 0 : 1
  private_key_openssh = local.create_keypair ? tls_private_key.generated_private_key[0].private_key_openssh : file(abspath(pathexpand(var.ssh_private_key_file)))
}

resource "aws_key_pair" "single_node" {
  count      = local.use_existing_keypair ? 0 : 1
  key_name   = "${var.prefix}-single-node"
  public_key = trimspace(data.tls_public_key.selected[0].public_key_openssh)
}

moved {
  from = aws_key_pair.single_node
  to   = aws_key_pair.single_node[0]
}

# Fails the plan when the key pair does not exist in the region
data "aws_key_pair" "existing" {
  count    = local.use_existing_keypair ? 1 : 0
  key_name = var.ssh_key_pair_name
}

resource "local_file" "ssh_config" {
  filename = "../${var.prefix}-ssh.config"
  content = join("", [
    for k, h in local.hosts : <<EOT

Host ${local.ssh_aliases[k]} ${local.host_names[k]} ${local.host_fqdns[k]}
  HostName ${aws_eip.node[k].public_ip}
  User ${local.ami_user}
  IdentityFile ${local.private_key_file}
  StrictHostKeyChecking no
  UserKnownHostsFile /dev/null
EOT
  ])
}
