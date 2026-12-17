terraform {
  required_version = ">= 1.5.0"

  required_providers {
    google = {
      source  = "hashicorp/google"
      version = "~> 6.0"
    }
    random = {
      source  = "hashicorp/random"
      version = "~> 3.6"
    }
    tls = {
      source  = "hashicorp/tls"
      version = "~> 4.0"
    }
  }

  # State is kept in a local file (terraform.tfstate). It is in .gitignore and
  # is never committed, because it contains the generated passwords.
  # For a real team use a GCS backend (it has locking), example:
  # backend "gcs" {
  #   bucket = "my-tf-state-bucket"
  #   prefix = "ci-aizhan-sagatova-4011"
  # }
}

provider "google" {
  project = var.project_id
  region  = var.region

  # needed for the budget API (it is billed to my project)
  user_project_override = true
  billing_project       = var.project_id
}
