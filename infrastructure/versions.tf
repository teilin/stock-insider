terraform {
  required_version = ">= 1.10"
  required_providers {
    hcloud = {
      source  = "hetznercloud/hcloud"
      version = "~> 1.70"
    }
  }

  # Remote state in Hetzner Object Storage (S3-compatible), shared by your
  # machine and GitHub Actions. Settings come from backend.hcl locally
  # (see backend.hcl.example) and from -backend-config flags in CI.
  backend "s3" {}
}

provider "hcloud" {
  token = var.hcloud_token
}
