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

output "vpc" {
  value       = aws_vpc.single_node
  description = "AWS VPC"
}

output "recipe" {
  value       = var.recipe
  description = "Recipe (cluster shape) this deployment was made with"
}

output "node" {
  value = {
    name       = local.node_name
    fqdn       = local.node_fqdn
    public_ip  = aws_eip.node[local.cm_key].public_ip
    private_ip = local.hosts[local.cm_key].instance.private_ip
  }
  description = "Cloudera Manager node details"
}

output "nodes" {
  value = [
    for k, h in local.hosts : {
      name       = local.host_names[k]
      fqdn       = local.host_fqdns[k]
      alias      = split(" ", local.ssh_aliases[k])[0]
      tiers      = h.tiers
      public_ip  = aws_eip.node[k].public_ip
      private_ip = h.instance.private_ip
    }
  ]
  description = "Every node of the cluster"
}

output "pricing" {
  value = {
    price_per_hour = sum([for g, spec in var.host_groups : try(tonumber(module.node[g].pricing.price_per_hour), 0) * spec.count])
    description    = join("; ", compact([for g, spec in var.host_groups : try("${spec.count} x ${module.node[g].pricing.price_description}", "")]))
  }
  description = "Estimated hourly cost of all nodes"
}
