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

variable "prefix" {
  type        = string
  description = "Deployment prefix for all cloud-provider assets"

  validation {
    condition     = length(var.prefix) >= 4 && length(var.prefix) <= 7
    error_message = "Valid length for prefix is between 4-7 characters."
  }
}

variable "region" {
  type        = string
  description = "AWS region"
}

variable "asset_tags" {
  type        = map(string)
  default     = {}
  description = "Map of tags applied to all cloud-provider assets"
}

variable "ssh_key_pair_name" {
  type        = string
  description = "Existing EC2 key pair to launch the instances with (a key pair is created per deployment when null)"
  default     = null
}

variable "ssh_private_key_file" {
  type        = string
  description = "Local SSH private key file path (generated when null)"
  default     = null
}

variable "vpc_cidr" {
  type        = string
  description = "VPC CIDR Block"
  default     = "10.20.0.0/16"
}

variable "private_domain" {
  type        = string
  description = "Domain used for the host FQDN (resolved locally via /etc/hosts)"
  default     = "cldr.arpa"
}

variable "vpc_ingress_cidr" {
  type        = list(string)
  description = "List of CIDR allowed to reach the node (all ports)"
}

variable "instance_type" {
  type        = string
  description = "EC2 instance type for the single node"
  default     = "r5a.2xlarge"
}

variable "root_volume_size" {
  type        = number
  description = "Root volume size (GB) for the single node"
  default     = 500
}
