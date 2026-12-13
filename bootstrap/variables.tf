variable "region" {
  description = "The only AWS Region the pipeline roles may use."
  type        = string
  default     = "eu-central-1"
}

# GitHub identity. The IDs are part of the OIDC "sub" claim for repositories created
# after 2026-07-15; the values below were confirmed by the oidc-claims probe in Phase 1.

variable "github_owner" {
  description = "GitHub account that owns the repository."
  type        = string
  default     = "pdobesh"
}

variable "github_owner_id" {
  description = "Numeric ID of the GitHub owner, as it appears in the OIDC sub claim."
  type        = string
  default     = "354404008"

  validation {
    condition     = can(regex("^[0-9]+$", var.github_owner_id))
    error_message = "github_owner_id must be the numeric owner ID."
  }
}

variable "github_repo" {
  description = "Repository name."
  type        = string
  default     = "projekt41"
}

variable "github_repo_id" {
  description = "Numeric ID of the repository, as it appears in the OIDC sub claim."
  type        = string
  default     = "1495127247"

  validation {
    condition     = can(regex("^[0-9]+$", var.github_repo_id))
    error_message = "github_repo_id must be the numeric repository ID."
  }
}

# What infra/ is allowed to manage.

variable "project_tag" {
  description = "Value of the Project tag on everything infra/ creates. gha-cleanup may terminate only instances with this tag."
  type        = string
  default     = "lab"
}

variable "infra_name_prefix" {
  description = "Name prefix of the resources infra/ manages. The node role and its instance profile are named <prefix>-node."
  type        = string
  default     = "lab"

  validation {
    condition     = can(regex("^[a-z][a-z0-9-]{1,20}$", var.infra_name_prefix)) && !startswith(var.infra_name_prefix, "gha")
    error_message = "Use 2-21 lowercase letters, digits or hyphens, starting with a letter and not with \"gha\" (the pipeline roles' prefix)."
  }
}

variable "state_key" {
  description = "Object key of the infra/ state in the state bucket."
  type        = string
  default     = "envs/lab/terraform.tfstate"
}

variable "allowed_instance_types" {
  description = "Instance types gha-apply may launch. Anything else is denied."
  type        = list(string)
  default     = ["m7i-flex.large"]
}

variable "max_volume_size_gb" {
  description = "Largest EBS volume gha-apply may create, in GiB."
  type        = number
  default     = 30
}

variable "allowed_ami_owners" {
  description = "AMI owners gha-apply may launch from. 099720109477 is Canonical, the public owner ID of the Ubuntu AMIs in the SSM parameters /aws/service/canonical/ubuntu/*."
  type        = list(string)
  default     = ["099720109477"]

  validation {
    condition     = length(var.allowed_ami_owners) > 0 && alltrue([for o in var.allowed_ami_owners : can(regex("^[0-9]{12}$", o))])
    error_message = "List at least one owner, each as a 12-digit owner ID."
  }
}

# Cost alerts.

variable "budget_email" {
  description = "Email address for the AWS Budgets alerts. Set it in terraform.tfvars, which is gitignored."
  type        = string
  sensitive   = true

  validation {
    condition     = can(regex("^[^@\\s]+@[^@\\s]+\\.[^@\\s]+$", var.budget_email))
    error_message = "budget_email must be an email address."
  }
}

variable "budget_alert_thresholds_usd" {
  description = "Monthly actual-cost thresholds in USD. The highest one is also the budget limit."
  type        = list(number)
  default     = [5, 10, 25]

  validation {
    condition     = length(var.budget_alert_thresholds_usd) >= 1 && length(var.budget_alert_thresholds_usd) <= 5
    error_message = "AWS Budgets allows 1 to 5 notifications per budget."
  }
}
