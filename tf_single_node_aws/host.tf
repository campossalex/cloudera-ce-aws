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

# ------- Hosts -------
# One module call per host group of the recipe (var.host_groups). Hosts are
# named <prefix>-<group>-NN, for example <prefix>-node-01 for onenode and
# <prefix>-master-01 / <prefix>-worker-01..03 for small.

module "node" {
  source     = "git::https://github.com/cloudera-labs/terraform-cloudera-ce-infrastructure-aws.git//modules/hosts?ref=main"
  for_each   = var.host_groups
  depends_on = [aws_key_pair.single_node, data.aws_ami.single_node, aws_route_table_association.public]

  providers = {
    aws                    = aws,
    aws.pricing_calculator = aws.price_calculator
  }

  name            = "${var.prefix}-${each.key}"
  quantity        = each.value.count
  image_id        = data.aws_ami.single_node.image_id
  instance_type   = each.value.instance_type
  ssh_key_pair    = local.key_name
  subnet_ids      = [aws_subnet.public.id]
  security_groups = [aws_security_group.single_node.id]
  public_ip       = true

  root_volume = {
    volume_size = each.value.root_volume_size
  }
}

locals {
  # Every host, keyed "<group>-<index>", in group order; the CM node is the
  # first host of the first group that carries the master tier.
  hosts = merge([
    for group, spec in var.host_groups : {
      for i in range(spec.count) : "${group}-${i}" => {
        group    = group
        index    = i
        tiers    = spec.tiers
        instance = module.node[group].hosts[i]
      }
    }
  ]...)

  master_group = [for group, spec in var.host_groups : group if contains(spec.tiers, "master")][0]
  cm_key       = "${local.master_group}-0"

  host_names = { for k, h in local.hosts : k => h.instance.tags.Name }
  host_fqdns = { for k, h in local.hosts : k => format("%s.%s", h.instance.tags.Name, var.private_domain) }

  # SSH aliases: the CM node is "master" (and "node", as before), workers are worker1..N
  worker_keys = [for k, h in local.hosts : k if k != local.cm_key]
  ssh_aliases = merge(
    { (local.cm_key) = "master node" },
    { for i, k in local.worker_keys : k => "worker${i + 1}" }
  )

  # Kept for the outputs and SSH config of the CM node
  node_name = local.host_names[local.cm_key]
  node_fqdn = local.host_fqdns[local.cm_key]
}

resource "aws_eip" "node" {
  for_each = local.hosts

  instance = each.value.instance.id
  domain   = "vpc"
  tags     = { Name = each.value.instance.tags.Name }
}

locals {
  host_tags = merge([
    for k, h in local.hosts : {
      for tag, value in merge(var.asset_tags, { Name = h.instance.tags.Name }) : "${k}/${tag}" => {
        host  = k
        key   = tag
        value = value
      }
    }
  ]...)
}

resource "aws_ec2_tag" "host_root_volume" {
  for_each = local.host_tags

  resource_id = local.hosts[each.value.host].instance.root_block_device[0].volume_id
  key         = each.value.key
  value       = each.value.key == "Name" ? "${each.value.value}-root" : each.value.value
}

resource "aws_ec2_tag" "host_network_interface" {
  for_each = local.host_tags

  resource_id = local.hosts[each.value.host].instance.primary_network_interface_id
  key         = each.value.key
  value       = each.value.value
}

# ------- Upgrades from the single-host layout -------
# Keep the instance and Elastic IP of onenode deployments made before recipes.

moved {
  from = module.node
  to   = module.node["node"]
}

moved {
  from = aws_eip.single_node
  to   = aws_eip.node["node-0"]
}

# The old tag resources were keyed by tag name only. Forget them without
# deleting the tags: the host_* resources above set the same tags again.
removed {
  from = aws_ec2_tag.root_volume
  lifecycle {
    destroy = false
  }
}

removed {
  from = aws_ec2_tag.network_interface
  lifecycle {
    destroy = false
  }
}
