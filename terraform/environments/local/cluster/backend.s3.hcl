bucket = "terraform-state"
key    = "observability-lab/cluster/terraform.tfstate"
region = "us-east-1"

endpoints = {
  s3 = "http://localhost:9000"
}

access_key                  = "minioadmin"
secret_key                  = "Min10!Obs3rvLab"
skip_credentials_validation = true
skip_metadata_api_check     = true
skip_region_validation      = true
skip_requesting_account_id  = true
use_path_style              = true
