# Plan-mode tests with a mocked provider: no AWS credentials, nothing is created.
# IDs are unknown in such a plan, so the assertions read only values set in the code.

mock_provider "aws" {}

variables {
  tags = {
    Project = "lab"
  }
}

run "security_group_has_no_inbound_rules" {
  command = plan

  assert {
    condition     = length(aws_security_group.this.ingress) == 0
    error_message = "The security group must have no inbound rule: the only way in is SSM."
  }

  assert {
    condition     = length(aws_security_group.this.egress) == 1
    error_message = "The security group must have exactly one inline outbound rule."
  }

  assert {
    condition = alltrue([
      for rule in aws_security_group.this.egress :
      rule.protocol == "-1" && rule.from_port == 0 && rule.to_port == 0 && tolist(rule.cidr_blocks) == tolist(["0.0.0.0/0"])
    ])
    error_message = "The outbound rule must allow all IPv4 traffic."
  }
}

run "subnet_is_public_through_the_internet_gateway" {
  command = plan

  assert {
    condition     = aws_vpc.this.cidr_block == "10.42.0.0/16" && aws_vpc.this.enable_dns_hostnames
    error_message = "The VPC must be 10.42.0.0/16 with DNS hostnames on."
  }

  assert {
    condition     = aws_subnet.public.map_public_ip_on_launch
    error_message = "The subnet must give the node a public IPv4 address for outbound traffic."
  }

  assert {
    condition     = cidrsubnet(aws_vpc.this.cidr_block, 8, 1) == aws_subnet.public.cidr_block
    error_message = "The default subnet must be 10.42.1.0/24 inside the VPC."
  }

  assert {
    condition     = aws_route.internet.destination_cidr_block == "0.0.0.0/0"
    error_message = "The route table must send the default route to the internet gateway."
  }
}

run "every_resource_is_tagged" {
  command = plan

  assert {
    condition = alltrue([
      for tags in [
        aws_vpc.this.tags,
        aws_subnet.public.tags,
        aws_internet_gateway.this.tags,
        aws_route_table.public.tags,
        aws_security_group.this.tags,
      ] :
      tags["Project"] == "lab" && startswith(tags["Name"], "lab-")
    ])
    error_message = "Every taggable resource must carry the given tags and a lab- Name tag."
  }
}

run "rejects_a_malformed_cidr" {
  command = plan

  variables {
    vpc_cidr = "10.42.0.0"
  }

  expect_failures = [var.vpc_cidr]
}

run "rejects_an_ipv6_cidr" {
  command = plan

  variables {
    public_subnet_cidr = "fd00:42::/64"
  }

  expect_failures = [var.public_subnet_cidr]
}
