output "instance_id" {
  description = "ID of the k3s node for SSM (aws ssm start-session --target <id>), or null while the node is off."
  value       = module.k3s_node.instance_id
}
