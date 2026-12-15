variable "name_prefix" {
  description = "The node's IAM role and instance profile are named <prefix>-node. gha-apply may write only lab-node (bootstrap output node_role_name)."
  type        = string
  default     = "lab"

  validation {
    condition     = can(regex("^[a-z][a-z0-9-]{1,20}$", var.name_prefix)) && !startswith(var.name_prefix, "gha")
    error_message = "Use 2-21 lowercase letters, digits or hyphens, starting with a letter and not with \"gha\" (the pipeline roles' prefix)."
  }
}

variable "node_enabled" {
  description = "Whether the node exists. Switching it off terminates the instance; switching it on creates a fresh one."
  type        = bool
  default     = false
  nullable    = false
}

variable "k3s_version" {
  description = "k3s release to install, for example v1.37.3+k3s1. Pinned in infra/envs/lab/lab.tfvars."
  type        = string

  validation {
    condition     = can(regex("^v[0-9]+\\.[0-9]+\\.[0-9]+\\+k3s[0-9]+$", var.k3s_version))
    error_message = "k3s_version must be a k3s release tag such as v1.37.3+k3s1. Release candidates are not allowed."
  }
}

variable "subnet_id" {
  description = "Public subnet for the node."
  type        = string
}

variable "security_group_id" {
  description = "Security group for the node. It must have no inbound rules."
  type        = string
}

variable "tags" {
  description = "Tags for every resource, including the root volume. Must include Project."
  type        = map(string)

  # gha-cleanup may terminate only instances tagged Project = lab. A node without the tag
  # could not be switched off by the nightly reaper.
  validation {
    condition     = try(var.tags["Project"], "") != ""
    error_message = "tags must include a non-empty Project tag: the reaper (gha-cleanup) can terminate only tagged instances."
  }
}
