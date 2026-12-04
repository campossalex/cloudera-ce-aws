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

# ------- Host AMI -------

locals {
  ami_user   = "ec2-user"
  ami_owners = ["309956199498"]
  ami_filters = {
    name         = ["RHEL-9.6.0_HVM-*"]
    architecture = ["x86_64"]
  }
}

data "aws_ami" "single_node" {
  owners      = local.ami_owners
  most_recent = true

  dynamic "filter" {
    for_each = local.ami_filters

    content {
      name   = filter.key
      values = filter.value
    }
  }
}

# ------- Single Node -------

module "node" {
  source     = "git::https://github.com/cloudera-labs/terraform-cloudera-ce-infrastructure-aws.git//modules/hosts?ref=main"
  depends_on = [aws_key_pair.single_node, data.aws_ami.single_node, aws_route_table_association.public]

  providers = {
    aws                    = aws,
    aws.pricing_calculator = aws.price_calculator
  }

  name            = "${var.prefix}-node"
  quantity        = 1
  image_id        = data.aws_ami.single_node.image_id
  instance_type   = var.instance_type
  ssh_key_pair    = aws_key_pair.single_node.key_name
  subnet_ids      = [aws_subnet.public.id]
  security_groups = [aws_security_group.single_node.id]
  public_ip       = true

  root_volume = {
    volume_size = var.root_volume_size
  }
}

resource "aws_eip" "single_node" {
  instance = module.node.hosts[0].id
  domain   = "vpc"
  tags     = { Name = module.node.hosts[0].tags.Name }
}

# Provider default_tags do not reach the root EBS volume or the primary network
# interface created with the instance, so tag them explicitly.
resource "aws_ec2_tag" "root_volume" {
  for_each = merge(var.asset_tags, { Name = "${module.node.hosts[0].tags.Name}-root" })

  resource_id = module.node.hosts[0].root_block_device[0].volume_id
  key         = each.key
  value       = each.value
}

resource "aws_ec2_tag" "network_interface" {
  for_each = merge(var.asset_tags, { Name = module.node.hosts[0].tags.Name })

  resource_id = module.node.hosts[0].primary_network_interface_id
  key         = each.key
  value       = each.value
}

locals {
  node_name = module.node.hosts[0].tags.Name
  node_fqdn = format("%s.%s", local.node_name, var.private_domain)
}
