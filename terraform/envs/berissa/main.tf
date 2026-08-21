# Individual Terraform root — composes group platform modules from develop.
#
# Database: Aiven MySQL (external). modules/data writes the envelope to
# LocalStack Secrets Manager only — it does not create RDS.
#
# Group modules (pinned to develop):
#   https://github.com/akezasaloi/regional-health-platform
#
# Setup:
#   export AIVEN_HOST AIVEN_PORT AIVEN_PASSWORD LOCALSTACK_AUTH_TOKEN
#   export TF_VAR_app_ami_id=ami-<12hex>   # after docker build + LocalStack AMI
#   make up TF_WHO=berissa

terraform {
  required_version = ">= 1.6"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = ">= 5.0"
    }
  }

  backend "s3" {}
}

provider "aws" {
  region                      = var.aws_region
  access_key                  = "test"
  secret_key                  = "test"
  skip_credentials_validation = true
  skip_metadata_api_check     = true
  skip_requesting_account_id  = true
  s3_use_path_style           = true
}

variable "aws_region" {
  type    = string
  default = "us-east-1"
}

# --- Aiven MySQL (from env / GitHub secrets — never commit real values) ---
variable "db_host" {
  type        = string
  description = "Aiven MySQL hostname."
}

variable "db_port" {
  type        = number
  description = "Aiven MySQL port."
}

variable "db_username" {
  type        = string
  description = "Aiven MySQL user (Hobby plan: avnadmin)."
  default     = "avnadmin"
}

variable "db_password" {
  type        = string
  sensitive   = true
  description = "Aiven MySQL password."
}

variable "db_name" {
  type    = string
  default = "capacity_lab"
}

variable "secret_name" {
  type    = string
  default = "regional-health/db"
}

# LocalStack EC2 AMI id (ami-<12hex>), not the full docker tag.
variable "app_ami_id" {
  type        = string
  description = "LocalStack EC2 AMI id: ami-<12hex>"
}

variable "app_url_override" {
  type        = string
  description = "Reachable URL for make verify when EC2 IP is not routable."
  default     = ""
}

module "data" {
  source = "git::https://github.com/akezasaloi/regional-health-platform.git//terraform/modules/data?ref=develop"

  db_host     = var.db_host
  db_port     = var.db_port
  db_username = var.db_username
  db_password = var.db_password
  db_name     = var.db_name
  secret_name = var.secret_name
}

module "service" {
  source = "git::https://github.com/akezasaloi/regional-health-platform.git//terraform/modules/service?ref=develop"

  app_ami_id  = var.app_ami_id
  secret_arn  = module.data.secret_arn
  db_endpoint = module.data.db_endpoint
  db_port     = module.data.db_port
}

output "db_endpoint" {
  value = module.data.db_endpoint
}

output "db_port" {
  value = module.data.db_port
}

output "secret_arn" {
  value     = module.data.secret_arn
  sensitive = true
}

output "instance_id" {
  value = module.service.instance_id
}

output "app_url" {
  value       = var.app_url_override != "" ? var.app_url_override : "http://${module.service.app_host}:${module.service.app_port}"
  description = "EC2 public IP + app port (ELBv2 not on LocalStack Hobby)."
}
