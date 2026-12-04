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

# ------- Network -------
# Single public subnet, no NAT gateway. Ingress is limited to vpc_ingress_cidr.

locals {
  vpc_name = "${var.prefix}-single-node"
}

data "aws_availability_zones" "available" {
  state = "available"
}

resource "aws_vpc" "single_node" {
  cidr_block           = var.vpc_cidr
  enable_dns_support   = true
  enable_dns_hostnames = true
  tags                 = { Name = local.vpc_name }
}

resource "aws_internet_gateway" "single_node" {
  vpc_id = aws_vpc.single_node.id
  tags   = { Name = "${local.vpc_name}-igw" }
}

resource "aws_subnet" "public" {
  vpc_id                  = aws_vpc.single_node.id
  cidr_block              = cidrsubnet(var.vpc_cidr, 8, 0)
  availability_zone       = data.aws_availability_zones.available.names[0]
  map_public_ip_on_launch = true
  tags                    = { Name = "${local.vpc_name}-public" }
}

resource "aws_route_table" "public" {
  vpc_id = aws_vpc.single_node.id
  tags   = { Name = "${local.vpc_name}-public" }

  route {
    cidr_block = "0.0.0.0/0"
    gateway_id = aws_internet_gateway.single_node.id
  }
}

resource "aws_route_table_association" "public" {
  subnet_id      = aws_subnet.public.id
  route_table_id = aws_route_table.public.id
}

resource "aws_security_group" "single_node" {
  vpc_id      = aws_vpc.single_node.id
  name        = "${local.vpc_name}-sg"
  description = "Single-node cluster traffic [${var.prefix}]"
  tags        = { Name = "${local.vpc_name}-sg" }
}

resource "aws_vpc_security_group_ingress_rule" "ingress_cidr" {
  for_each = toset(var.vpc_ingress_cidr)

  security_group_id = aws_security_group.single_node.id
  description       = "All traffic from allowed CIDR"
  ip_protocol       = "-1"
  cidr_ipv4         = each.value
}

resource "aws_vpc_security_group_ingress_rule" "self" {
  security_group_id            = aws_security_group.single_node.id
  description                  = "All traffic from within the security group"
  ip_protocol                  = "-1"
  referenced_security_group_id = aws_security_group.single_node.id
}

resource "aws_vpc_security_group_egress_rule" "all" {
  security_group_id = aws_security_group.single_node.id
  description       = "All outbound traffic"
  ip_protocol       = "-1"
  cidr_ipv4         = "0.0.0.0/0"
}
