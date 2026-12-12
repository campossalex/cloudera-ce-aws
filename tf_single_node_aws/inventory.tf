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

# ------- Ansible Inventory -------

# Groups: cluster_nodes (every host), cm_server (the Cloudera Manager node),
# tier_<tier> (hosts carrying that tier), and single_node (the same hosts as
# cluster_nodes, kept for commands written before recipes).

locals {
  tiers = distinct(flatten([for k, h in local.hosts : h.tiers]))
}

resource "ansible_group" "cluster_nodes" {
  name = "cluster_nodes"
  variables = {
    ansible_user                 = local.ami_user
    ansible_ssh_private_key_file = local.private_key_file
    ansible_ssh_common_args      = "-o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null"
    recipe                       = var.recipe
  }
}

resource "ansible_group" "single_node" {
  name = "single_node"
}

resource "ansible_group" "cm_server" {
  name = "cm_server"
}

resource "ansible_group" "tier" {
  for_each = toset(local.tiers)
  name     = "tier_${each.key}"
}

resource "ansible_host" "node" {
  for_each = local.hosts

  name = local.host_fqdns[each.key]
  groups = concat(
    [ansible_group.cluster_nodes.name, ansible_group.single_node.name],
    each.key == local.cm_key ? [ansible_group.cm_server.name] : [],
    [for t in each.value.tiers : ansible_group.tier[t].name]
  )

  variables = {
    ansible_host = aws_eip.node[each.key].public_ip
    private_ip   = each.value.instance.private_ip
    recipe_tiers = jsonencode(each.value.tiers)
  }
}
