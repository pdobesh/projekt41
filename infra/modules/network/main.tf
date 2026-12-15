# One VPC with one public subnet. The node gets an auto-assigned public IPv4 address for
# outbound traffic only: no NAT gateway (about 35 USD a month) and no Elastic IP (billed
# while unattached). Nothing listens on that address, because the security group has no
# inbound rule. The way in is SSM Session Manager, which the node's agent reaches outbound.

resource "aws_vpc" "this" {
  cidr_block           = var.vpc_cidr
  enable_dns_support   = true
  enable_dns_hostnames = true

  tags = merge(var.tags, { Name = "${var.name_prefix}-vpc" })
}

resource "aws_subnet" "public" {
  vpc_id                  = aws_vpc.this.id
  cidr_block              = var.public_subnet_cidr
  map_public_ip_on_launch = true

  tags = merge(var.tags, { Name = "${var.name_prefix}-public" })
}

resource "aws_internet_gateway" "this" {
  vpc_id = aws_vpc.this.id

  tags = merge(var.tags, { Name = "${var.name_prefix}-igw" })
}

resource "aws_route_table" "public" {
  vpc_id = aws_vpc.this.id

  tags = merge(var.tags, { Name = "${var.name_prefix}-public" })
}

resource "aws_route" "internet" {
  route_table_id         = aws_route_table.public.id
  destination_cidr_block = "0.0.0.0/0"
  gateway_id             = aws_internet_gateway.this.id
}

resource "aws_route_table_association" "public" {
  subnet_id      = aws_subnet.public.id
  route_table_id = aws_route_table.public.id
}

# Rules are written inline, not as aws_vpc_security_group_*_rule resources: those change
# rules in place with ModifySecurityGroupRules, which gha-apply is denied. The provider
# changes inline rules with Revoke and Authorize calls instead.
resource "aws_security_group" "this" {
  name        = "${var.name_prefix}-node"
  description = "k3s node: no inbound rules, all outbound traffic"
  vpc_id      = aws_vpc.this.id

  # Written out on purpose. Left out, the attribute is unknown until apply, so the tests
  # could not check it, and rules added outside Terraform would not show up as a change.
  ingress = []

  egress {
    description = "All outbound: SSM endpoints, k3s release downloads, container images, apt"
    protocol    = "-1"
    from_port   = 0
    to_port     = 0
    cidr_blocks = ["0.0.0.0/0"]
  }

  tags = merge(var.tags, { Name = "${var.name_prefix}-node" })
}
