variable "region" {
  description = "The only AWS Region the pipeline roles may use."
  type        = string
  default     = "eu-north-1"

  validation {
    condition     = can(regex("^[a-z]{2}(-[a-z]+)+-[0-9]$", var.region))
    error_message = "region must be an AWS Region code such as eu-north-1."
  }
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
  description = "Repository name, exactly as GitHub shows it (it is part of the OIDC sub claim). The state bucket name is derived from it in S3-safe form."
  type        = string
  default     = "projekt41"

  validation {
    condition     = can(regex("[A-Za-z0-9]", var.github_repo))
    error_message = "github_repo must contain at least one letter or digit."
  }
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

  validation {
    condition     = length(var.allowed_instance_types) > 0 && alltrue([for t in var.allowed_instance_types : can(regex("^[a-z0-9-]+\\.[a-z0-9]+$", t))])
    error_message = "List at least one instance type, each like m7i-flex.large."
  }
}

variable "max_volume_size_gb" {
  description = "Largest EBS volume gha-apply may create, in GiB."
  type        = number
  default     = 30
}

variable "allowed_ami_owners" {
  description = "AMI owners gha-apply may launch from, as the condition key ec2:Owner reports them. For an AMI with the owner alias amazon it is \"amazon\": Amazon's own AMIs and those of verified providers, among them Canonical's Ubuntu AMIs in /aws/service/canonical/ubuntu/*. For other AMIs it is the owner ID; 099720109477 is Canonical."
  type        = list(string)
  default     = ["amazon", "099720109477"]

  # aws-marketplace stays out: Marketplace AMIs can bill per hour.
  validation {
    condition     = length(var.allowed_ami_owners) > 0 && alltrue([for o in var.allowed_ami_owners : can(regex("^([0-9]{12}|amazon)$", o))])
    error_message = "List at least one owner, each as \"amazon\" or a 12-digit owner ID. aws-marketplace is not allowed."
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

  # The placeholder from terraform.tfvars.example would send every alert nowhere.
  validation {
    condition     = !can(regex("@example\\.(com|org|net)$", lower(var.budget_email)))
    error_message = "budget_email is still the placeholder from terraform.tfvars.example. Set your own address."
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

  validation {
    condition     = alltrue([for t in var.budget_alert_thresholds_usd : t > 0]) && length(distinct(var.budget_alert_thresholds_usd)) == length(var.budget_alert_thresholds_usd)
    error_message = "Thresholds must be positive and distinct: AWS Budgets rejects two identical notifications."
  }
}
