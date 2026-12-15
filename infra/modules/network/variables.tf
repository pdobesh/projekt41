variable "name_prefix" {
  description = "Prefix of the Name tag of every resource, and of the security group name."
  type        = string
  default     = "lab"

  validation {
    condition     = can(regex("^[a-z][a-z0-9-]{1,20}$", var.name_prefix))
    error_message = "name_prefix must be 2-21 lowercase letters, digits or hyphens, starting with a letter."
  }
}

variable "vpc_cidr" {
  description = "IPv4 CIDR block of the VPC."
  type        = string
  default     = "10.42.0.0/16"

  validation {
    condition     = can(cidrhost(var.vpc_cidr, 0)) && !strcontains(var.vpc_cidr, ":")
    error_message = "vpc_cidr must be an IPv4 CIDR block such as 10.42.0.0/16."
  }
}

variable "public_subnet_cidr" {
  description = "IPv4 CIDR block of the public subnet. It must lie inside vpc_cidr."
  type        = string
  default     = "10.42.1.0/24"

  validation {
    condition     = can(cidrhost(var.public_subnet_cidr, 0)) && !strcontains(var.public_subnet_cidr, ":")
    error_message = "public_subnet_cidr must be an IPv4 CIDR block such as 10.42.1.0/24."
  }
}

variable "tags" {
  description = "Tags for every resource. Each resource adds its own Name tag."
  type        = map(string)
  default     = {}
  nullable    = false
}
