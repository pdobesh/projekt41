output "instance_id" {
  description = "ID of the node, or null while node_enabled is false."
  value       = try(aws_instance.this[0].id, null)
}
