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

# Checks the host layout of each recipe with mocked providers (no AWS calls):
#   cd tf_single_node_aws && terraform init && terraform test

mock_provider "aws" {
  mock_data "aws_availability_zones" {
    defaults = { names = ["eu-central-1a"] }
  }
  mock_data "aws_ami" {
    defaults = { image_id = "ami-123", platform_details = "Red Hat Enterprise Linux" }
  }
  mock_resource "aws_instance" {
    defaults = {
      private_ip        = "10.20.0.10"
    }
  }
}
mock_provider "aws" {
  alias = "price_calculator"
  mock_data "aws_pricing_product" {
    defaults = {
      result = "{\"terms\":{\"OnDemand\":{\"a\":{\"priceDimensions\":{\"b\":{\"pricePerUnit\":{\"USD\":\"0.452\"},\"description\":\"r5a.2xlarge RHEL\"}}}}}}"
    }
  }
}
mock_provider "tls" {
  mock_resource "tls_private_key" {
    defaults = { private_key_openssh = "x", private_key_pem = "x" }
  }
  mock_data "tls_public_key" {
    defaults = { public_key_openssh = "ssh-rsa AAAA" }
  }
}
mock_provider "local" {}
mock_provider "ansible" {}

variables {
  prefix           = "acsn"
  region           = "eu-central-1"
  vpc_ingress_cidr = ["1.2.3.4/32"]
}

run "onenode" {
  command = apply
  assert {
    condition     = length(ansible_host.node) == 1 && output.recipe == "onenode"
    error_message = "onenode should have one host"
  }
  assert {
    condition     = contains(keys(aws_eip.node), "node-0")
    error_message = "onenode EIP key must stay node-0 for the moved block"
  }
}

run "small" {
  command = apply
  variables {
    recipe = "small"
    host_groups = {
      master = { count = 1, instance_type = "r5a.2xlarge", root_volume_size = 300, tiers = ["master"] }
      worker = { count = 3, instance_type = "r5a.2xlarge", root_volume_size = 500, tiers = ["worker"] }
    }
  }
  assert {
    condition     = length(ansible_host.node) == 4 && length(output.nodes) == 4
    error_message = "small should have four hosts"
  }
  assert {
    condition     = contains(ansible_host.node["master-0"].groups, "cm_server") && !contains(ansible_host.node["worker-0"].groups, "cm_server")
    error_message = "only the master is the CM server"
  }
  assert {
    condition     = contains(ansible_host.node["worker-2"].groups, "tier_worker") && ansible_host.node["worker-2"].variables.recipe_tiers == "[\"worker\"]"
    error_message = "workers carry the worker tier"
  }
  assert {
    condition     = jsonencode(sort([for n in output.nodes : n.alias])) == jsonencode(["master", "worker1", "worker2", "worker3"])
    error_message = "ssh aliases"
  }
  assert {
    condition     = output.pricing.price_per_hour == 0.452 * 4
    error_message = "pricing sums all hosts"
  }
}
