terraform {
  required_version = ">= 1.5.0"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 5.80"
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
  # For a real team use an S3 backend with locking, example:
  # backend "s3" {
  #   bucket       = "my-tf-state-bucket"
  #   key          = "ci-aizhan-sagatova-4011/terraform.tfstate"
  #   region       = "eu-central-1"
  #   use_lockfile = true
  #   encrypt      = true
  # }
}

provider "aws" {
  region = var.region

  # every resource gets the Project tag with my prefix
  default_tags {
    tags = {
      Project = var.prefix
      Owner   = "aizhan-sagatova"
    }
  }
}
