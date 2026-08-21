# Remote state — copy into terraform/envs/<who>/backend.hcl
# Bucket + lock table are created by bootstrap/tfstate.sh

bucket         = "tfstate-regional-health"
key            = "envs/CHANGE_ME/terraform.tfstate"
region         = "us-east-1"
dynamodb_table = "tfstate-lock"
encrypt        = true

use_path_style              = true
skip_credentials_validation = true
skip_metadata_api_check     = true
skip_region_validation      = true
skip_requesting_account_id  = true

endpoints = {
  s3       = "http://localhost:4566"
  dynamodb = "http://localhost:4566"
  sts      = "http://localhost:4566"
  iam      = "http://localhost:4566"
}
