terraform {
  backend "s3" {
    # Configure the unique bucket, key, and region through backend.hcl.
    encrypt      = true
    use_lockfile = true
  }
}
