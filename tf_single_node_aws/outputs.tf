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

output "node" {
  value = {
    name       = local.node_name
    fqdn       = local.node_fqdn
    public_ip  = aws_eip.single_node.public_ip
    private_ip = module.node.hosts[0].private_ip
  }
  description = "Single node details"
}

output "pricing" {
  value = {
    price_per_hour = try(module.node.pricing.price_per_hour, 0)
    description    = try(module.node.pricing.description, "")
  }
  description = "Estimated hourly cost of the single node"
}
