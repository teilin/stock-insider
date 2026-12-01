variable "hcloud_token" {
  description = "Hetzner Cloud API token (read/write). Prefer TF_VAR_hcloud_token."
  type        = string
  sensitive   = true
}

variable "name" {
  description = "Prefix for all resources."
  type        = string
  default     = "stock-insider"
}

variable "ssh_public_keys" {
  description = "SSH public keys allowed to log in as root: yours and the GitHub Actions deploy key."
  type        = list(string)
}

variable "server_type" {
  description = "Hetzner server type. Check availability with `hcloud server-type list`."
  type        = string
  default     = "cx23" # 2 vCPU / 4 GB - enough for Postgres + API + Next.js
}

variable "location" {
  description = "Hetzner location (fsn1, nbg1, hel1, ...)."
  type        = string
  default     = "nbg1"
}

variable "image" {
  type    = string
  default = "ubuntu-24.04"
}

variable "volume_size" {
  description = "Size in GB of the data volume holding Postgres and Caddy state."
  type        = number
  default     = 20
}

variable "ssh_allowed_cidrs" {
  description = "CIDRs allowed to reach SSH. GitHub-hosted runners deploy over SSH from changing IPs, so keep this open (key-only auth + fail2ban) unless you use self-hosted runners."
  type        = list(string)
  default     = ["0.0.0.0/0", "::/0"]
}
