terraform {
  required_version = ">= 1.11"
  required_providers {
    local = {
      source  = "hashicorp/local"
      version = ">= 2.6.0"
    }
    scaleway = {
      source  = "scaleway/scaleway"
      version = ">= 2.96.0"
    }
    time = {
      source  = "hashicorp/time"
      version = ">= 0.9.0"
    }
  }
}
