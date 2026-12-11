variable "aws_region" {
  description = "AWS region to deploy the multi-tier infrastructure."
  type        = string
  default     = "eu-central-1"
}

variable "project_name" {
  description = "Prefix used for resource names and tags."
  type        = string
  default     = "vprofile"
}

variable "vpc_cidr" {
  description = "CIDR block for the VPC."
  type        = string
  default     = "10.0.0.0/16"
}

variable "key_name" {
  description = "Existing EC2 Key Pair name in the target AWS region."
  type        = string
  default     = "my-laptop-key"
}

variable "ssh_cidr" {
  description = "CIDR block allowed to SSH into public instances (restrict to <your-ip>/32 in production)."
  type        = string
  default     = "0.0.0.0/0"
}

variable "instance_type" {
  description = "EC2 instance type for all tiers."
  type        = string
  default     = "t3.micro"
}

variable "private_zone_name" {
  description = "Route 53 Private Hosted Zone domain name."
  type        = string
  default     = "vprofile.mikha"
}

variable "create_nat_gateway" {
  description = "Whether to provision a NAT Gateway in public subnet 2 so private instances can install packages."
  type        = bool
  default     = true
}
