terraform {
  required_version = ">= 1.17"

  required_providers {
    cloudflare = {
      source  = "cloudflare/cloudflare"
      version = "= 5.30.0"
    }
  }
}

# Auth: CLOUDFLARE_API_TOKEN from the environment (tf.sh reads it from the repo-root .env).
provider "cloudflare" {}
