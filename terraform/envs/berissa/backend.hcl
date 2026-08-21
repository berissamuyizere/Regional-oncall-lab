bucket         = "tfstate-regional-health"
key            = "envs/berissa/terraform.tfstate"
region         = "us-east-1"
dynamodb_table = "tfstate-lock"
encrypt        = true

# Point backend at LocalStack (tflocal rewrites the provider, not always the backend).
use_path_style                = true
skip_credentials_validation   = true
skip_metadata_api_check       = true
skip_region_validation        = true
skip_requesting_account_id    = true

endpoints = {
  s3       = "http://localhost:4566"
  dynamodb = "http://localhost:4566"
  sts      = "http://localhost:4566"
  iam      = "http://localhost:4566"
}
