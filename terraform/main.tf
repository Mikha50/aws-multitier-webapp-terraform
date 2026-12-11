terraform {
  required_version = ">= 1.5.0"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 5.0"
    }
  }
}

provider "aws" {
  region = var.aws_region
}

data "aws_availability_zones" "available" {
  state = "available"
}

# Latest Ubuntu 24.04 LTS AMI (Canonical) for Nginx reverse proxy
data "aws_ami" "ubuntu" {
  most_recent = true
  owners      = ["099720109477"]

  filter {
    name   = "name"
    values = ["ubuntu/images/hvm-ssd-gp3/ubuntu-noble-24.04-amd64-server-*"]
  }

  filter {
    name   = "virtualization-type"
    values = ["hvm"]
  }
}

# Latest RHEL 9 AMI (Red Hat) for App, DB, Memcached, and RabbitMQ tiers
data "aws_ami" "rhel9" {
  most_recent = true
  owners      = ["309956199498"]

  filter {
    name   = "name"
    values = ["RHEL-9.*_HVM-*-x86_64-*"]
  }

  filter {
    name   = "virtualization-type"
    values = ["hvm"]
  }
}

locals {
  az_a = data.aws_availability_zones.available.names[0]
  az_b = data.aws_availability_zones.available.names[1]

  common_tags = {
    Project   = var.project_name
    ManagedBy = "Terraform"
  }
}

# -----------------------------------------------------------------------------
# VPC & Subnets
# -----------------------------------------------------------------------------

resource "aws_vpc" "main" {
  cidr_block           = var.vpc_cidr
  enable_dns_support   = true
  enable_dns_hostnames = true

  tags = merge(local.common_tags, {
    Name = "${var.project_name}-vpc"
  })
}

resource "aws_subnet" "public_a" {
  vpc_id                  = aws_vpc.main.id
  cidr_block              = cidrsubnet(var.vpc_cidr, 4, 0) # 10.0.0.0/20
  availability_zone       = local.az_a
  map_public_ip_on_launch = true

  tags = merge(local.common_tags, {
    Name = "${var.project_name}-subnet-public1-${local.az_a}"
  })
}

resource "aws_subnet" "public_b" {
  vpc_id                  = aws_vpc.main.id
  cidr_block              = cidrsubnet(var.vpc_cidr, 4, 1) # 10.0.16.0/20
  availability_zone       = local.az_b
  map_public_ip_on_launch = true

  tags = merge(local.common_tags, {
    Name = "${var.project_name}-subnet-public2-${local.az_b}"
  })
}

resource "aws_subnet" "private_a" {
  vpc_id            = aws_vpc.main.id
  cidr_block        = cidrsubnet(var.vpc_cidr, 4, 8) # 10.0.128.0/20
  availability_zone = local.az_a

  tags = merge(local.common_tags, {
    Name = "${var.project_name}-subnet-private1-${local.az_a}"
  })
}

resource "aws_subnet" "private_b" {
  vpc_id            = aws_vpc.main.id
  cidr_block        = cidrsubnet(var.vpc_cidr, 4, 9) # 10.0.144.0/20
  availability_zone = local.az_b

  tags = merge(local.common_tags, {
    Name = "${var.project_name}-subnet-private2-${local.az_b}"
  })
}

# -----------------------------------------------------------------------------
# Internet Gateway, NAT Gateway, S3 Endpoint & Route Tables
# -----------------------------------------------------------------------------

resource "aws_internet_gateway" "igw" {
  vpc_id = aws_vpc.main.id

  tags = merge(local.common_tags, {
    Name = "${var.project_name}-igw"
  })
}

resource "aws_route_table" "public" {
  vpc_id = aws_vpc.main.id

  route {
    cidr_block = "0.0.0.0/0"
    gateway_id = aws_internet_gateway.igw.id
  }

  tags = merge(local.common_tags, {
    Name = "${var.project_name}-rtb-public"
  })
}

resource "aws_route_table_association" "public_a" {
  subnet_id      = aws_subnet.public_a.id
  route_table_id = aws_route_table.public.id
}

resource "aws_route_table_association" "public_b" {
  subnet_id      = aws_subnet.public_b.id
  route_table_id = aws_route_table.public.id
}

resource "aws_eip" "nat" {
  count  = var.create_nat_gateway ? 1 : 0
  domain = "vpc"

  tags = merge(local.common_tags, {
    Name = "${var.project_name}-nat-eip"
  })

  depends_on = [aws_internet_gateway.igw]
}

resource "aws_nat_gateway" "main" {
  count         = var.create_nat_gateway ? 1 : 0
  allocation_id = aws_eip.nat[0].id
  subnet_id     = aws_subnet.public_b.id

  tags = merge(local.common_tags, {
    Name = "${var.project_name}-nat-gw"
  })

  depends_on = [aws_internet_gateway.igw]
}

resource "aws_route_table" "private" {
  vpc_id = aws_vpc.main.id

  dynamic "route" {
    for_each = var.create_nat_gateway ? [1] : []
    content {
      cidr_block     = "0.0.0.0/0"
      nat_gateway_id = aws_nat_gateway.main[0].id
    }
  }

  tags = merge(local.common_tags, {
    Name = "${var.project_name}-rtb-private"
  })
}

resource "aws_route_table_association" "private_a" {
  subnet_id      = aws_subnet.private_a.id
  route_table_id = aws_route_table.private.id
}

resource "aws_route_table_association" "private_b" {
  subnet_id      = aws_subnet.private_b.id
  route_table_id = aws_route_table.private.id
}

resource "aws_vpc_endpoint" "s3" {
  vpc_id            = aws_vpc.main.id
  service_name      = "com.amazonaws.${var.aws_region}.s3"
  vpc_endpoint_type = "Gateway"
  route_table_ids   = [aws_route_table.private.id]

  tags = merge(local.common_tags, {
    Name = "${var.project_name}-s3-endpoint"
  })
}

# -----------------------------------------------------------------------------
# Security Groups
# -----------------------------------------------------------------------------

resource "aws_security_group" "frontend" {
  name        = "Frontend"
  description = "Allow HTTP (80) and SSH (22) to Nginx reverse proxy"
  vpc_id      = aws_vpc.main.id

  tags = merge(local.common_tags, {
    Name = "Frontend"
  })
}

resource "aws_vpc_security_group_ingress_rule" "frontend_http" {
  security_group_id = aws_security_group.frontend.id
  cidr_ipv4         = "0.0.0.0/0"
  from_port         = 80
  to_port           = 80
  ip_protocol       = "tcp"
}

resource "aws_vpc_security_group_ingress_rule" "frontend_ssh" {
  security_group_id = aws_security_group.frontend.id
  cidr_ipv4         = var.ssh_cidr
  from_port         = 22
  to_port           = 22
  ip_protocol       = "tcp"
}

resource "aws_vpc_security_group_egress_rule" "frontend_all_out" {
  security_group_id = aws_security_group.frontend.id
  cidr_ipv4         = "0.0.0.0/0"
  ip_protocol       = "-1"
}

resource "aws_security_group" "backend" {
  name        = "Backend"
  description = "Allow Tomcat (8080) from Frontend and internal tier traffic (3306, 11211, 5672, ICMP)"
  vpc_id      = aws_vpc.main.id

  tags = merge(local.common_tags, {
    Name = "Backend"
  })
}

resource "aws_vpc_security_group_ingress_rule" "backend_tomcat_from_frontend" {
  security_group_id            = aws_security_group.backend.id
  referenced_security_group_id = aws_security_group.frontend.id
  from_port                    = 8080
  to_port                      = 8080
  ip_protocol                  = "tcp"
}

resource "aws_vpc_security_group_ingress_rule" "backend_mysql_internal" {
  security_group_id            = aws_security_group.backend.id
  referenced_security_group_id = aws_security_group.backend.id
  from_port                    = 3306
  to_port                      = 3306
  ip_protocol                  = "tcp"
}

resource "aws_vpc_security_group_ingress_rule" "backend_memcached_internal" {
  security_group_id            = aws_security_group.backend.id
  referenced_security_group_id = aws_security_group.backend.id
  from_port                    = 11211
  to_port                      = 11211
  ip_protocol                  = "tcp"
}

resource "aws_vpc_security_group_ingress_rule" "backend_rabbitmq_internal" {
  security_group_id            = aws_security_group.backend.id
  referenced_security_group_id = aws_security_group.backend.id
  from_port                    = 5672
  to_port                      = 5672
  ip_protocol                  = "tcp"
}

resource "aws_vpc_security_group_ingress_rule" "backend_icmp_internal" {
  security_group_id            = aws_security_group.backend.id
  referenced_security_group_id = aws_security_group.backend.id
  from_port                    = -1
  to_port                      = -1
  ip_protocol                  = "icmp"
}

resource "aws_vpc_security_group_ingress_rule" "backend_ssh" {
  security_group_id = aws_security_group.backend.id
  cidr_ipv4         = var.ssh_cidr
  from_port         = 22
  to_port           = 22
  ip_protocol       = "tcp"
}

resource "aws_vpc_security_group_egress_rule" "backend_all_out" {
  security_group_id = aws_security_group.backend.id
  cidr_ipv4         = "0.0.0.0/0"
  ip_protocol       = "-1"
}

# -----------------------------------------------------------------------------
# EC2 Instances
# -----------------------------------------------------------------------------

resource "aws_instance" "db01" {
  ami                    = data.aws_ami.rhel9.id
  instance_type          = var.instance_type
  subnet_id              = aws_subnet.private_b.id
  vpc_security_group_ids = [aws_security_group.backend.id]
  key_name               = var.key_name
  user_data              = file("${path.module}/../scripts/userdata/db-mariadb.sh")

  tags = merge(local.common_tags, {
    Name = "db01"
    Tier = "Database"
  })

  depends_on = [aws_route_table_association.private_b, aws_nat_gateway.main]
}

resource "aws_instance" "mq01" {
  ami                    = data.aws_ami.rhel9.id
  instance_type          = var.instance_type
  subnet_id              = aws_subnet.private_b.id
  vpc_security_group_ids = [aws_security_group.backend.id]
  key_name               = var.key_name
  user_data              = file("${path.module}/../scripts/userdata/memcached.sh")

  tags = merge(local.common_tags, {
    Name = "mq01"
    Tier = "Cache"
  })

  depends_on = [aws_route_table_association.private_b, aws_nat_gateway.main]
}

resource "aws_instance" "rmq01" {
  ami                    = data.aws_ami.rhel9.id
  instance_type          = var.instance_type
  subnet_id              = aws_subnet.private_b.id
  vpc_security_group_ids = [aws_security_group.backend.id]
  key_name               = var.key_name
  user_data              = file("${path.module}/../scripts/userdata/rabbitmq.sh")

  tags = merge(local.common_tags, {
    Name = "rmq01"
    Tier = "Queue"
  })

  depends_on = [aws_route_table_association.private_b, aws_nat_gateway.main]
}

resource "aws_instance" "app01" {
  ami                    = data.aws_ami.rhel9.id
  instance_type          = var.instance_type
  subnet_id              = aws_subnet.public_a.id
  vpc_security_group_ids = [aws_security_group.backend.id]
  key_name               = var.key_name
  user_data              = file("${path.module}/../scripts/userdata/app-tomcat.sh")

  tags = merge(local.common_tags, {
    Name = "app01"
    Tier = "Application"
  })

  depends_on = [
    aws_route53_record.db01,
    aws_route53_record.mq01,
    aws_route53_record.rmq01
  ]
}

resource "aws_instance" "nginx" {
  ami                    = data.aws_ami.ubuntu.id
  instance_type          = var.instance_type
  subnet_id              = aws_subnet.public_a.id
  vpc_security_group_ids = [aws_security_group.frontend.id]
  key_name               = var.key_name
  user_data              = file("${path.module}/../scripts/userdata/nginx.sh")

  tags = merge(local.common_tags, {
    Name = "nginx"
    Tier = "WebProxy"
  })

  depends_on = [aws_route53_record.app01]
}

# -----------------------------------------------------------------------------
# Route 53 Private Hosted Zone & DNS Records
# -----------------------------------------------------------------------------

resource "aws_route53_zone" "private" {
  name = var.private_zone_name

  vpc {
    vpc_id = aws_vpc.main.id
  }

  tags = local.common_tags
}

resource "aws_route53_record" "app01" {
  zone_id = aws_route53_zone.private.zone_id
  name    = "app01.${var.private_zone_name}"
  type    = "A"
  ttl     = 300
  records = [aws_instance.app01.private_ip]
}

resource "aws_route53_record" "db01" {
  zone_id = aws_route53_zone.private.zone_id
  name    = "db01.${var.private_zone_name}"
  type    = "A"
  ttl     = 300
  records = [aws_instance.db01.private_ip]
}

resource "aws_route53_record" "mq01" {
  zone_id = aws_route53_zone.private.zone_id
  name    = "mq01.${var.private_zone_name}"
  type    = "A"
  ttl     = 300
  records = [aws_instance.mq01.private_ip]
}

resource "aws_route53_record" "rmq01" {
  zone_id = aws_route53_zone.private.zone_id
  name    = "rmq01.${var.private_zone_name}"
  type    = "A"
  ttl     = 300
  records = [aws_instance.rmq01.private_ip]
}
