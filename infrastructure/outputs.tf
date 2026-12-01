output "ipv4" {
  value = hcloud_server.app.ipv4_address
}

output "ipv6" {
  value = hcloud_server.app.ipv6_address
}

output "ssh" {
  value = "ssh root@${hcloud_server.app.ipv4_address}"
}

output "deploy" {
  value = "./scripts/deploy.sh ${hcloud_server.app.ipv4_address}"
}
