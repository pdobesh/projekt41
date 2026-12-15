output "vpc_id" {
  description = "ID of the VPC."
  value       = aws_vpc.this.id
}

output "subnet_id" {
  description = "ID of the public subnet, available only once the subnet has its internet route."
  value       = aws_subnet.public.id

  # The node installs k3s at first boot and runs that script only once, so it must not
  # start before the subnet can reach the internet.
  depends_on = [aws_route.internet, aws_route_table_association.public]
}

output "security_group_id" {
  description = "ID of the node's security group (no inbound rules)."
  value       = aws_security_group.this.id
}
