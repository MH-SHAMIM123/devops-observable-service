project_name         = "devops-observable-service"
environment          = "production"
aws_region           = "us-east-1"
instance_type        = "t3.micro"
app_version          = "1.0.0"
log_retention_days   = 30
ecr_images_to_retain = 10

# Restrict this to trusted client IPs/CIDRs for non-public deployments.
http_ingress_cidr_blocks = ["0.0.0.0/0"]
