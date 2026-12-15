variable "region" {
  description = "AWS Region of the lab. The pipeline roles may change EC2 only in eu-north-1."
  type        = string
  default     = "eu-north-1"

  validation {
    condition     = can(regex("^[a-z]{2}(-[a-z]+)+-[0-9]$", var.region))
    error_message = "region must be an AWS Region code such as eu-north-1."
  }
}

variable "node_enabled" {
  description = "Whether the k3s node exists. Only session.yml start passes true; every apply from main and every reaper run leaves it off."
  type        = bool
  default     = false
  nullable    = false
}

variable "k3s_version" {
  description = "k3s release to install. Pinned in lab.tfvars only, so a bump is one line."
  type        = string
}
