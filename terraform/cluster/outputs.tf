# Copyright 2026 Google LLC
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

output "cluster_nodes_ips" {
  value = { for k, v in google_compute_instance.gdc_vms : k => v.network_interface[0].network_ip }
}

output "cluster_nodes_names" {
  value = { for k, v in google_compute_instance.gdc_vms : k => v.name }
}

output "cluster_router_ip" {
  value = google_compute_instance.cluster_router.network_interface[0].network_ip
}

output "cluster_router_name" {
  value = google_compute_instance.cluster_router.name
}

output "cluster_name" { value = var.cluster_name }
output "bmctl_version" { value = var.bmctl_version }
output "project_id" { value = var.project_id }
output "zone" { value = var.zone }
output "region" { value = var.region }
output "node_storage_size" { value = var.node_storage_size }
