locals {
  # gha-apply may write only the IAM role and instance profile lab-node.
  name_prefix = "lab"

  # gha-cleanup may terminate only instances tagged Project = lab (bootstrap variable
  # project_tag). Repo names the repository that manages the resource: other projects
  # may share the account and region.
  tags = {
    Project     = "lab"
    Environment = "lab"
    ManagedBy   = "terraform"
    Repo        = "github.com/pdobesh/projekt41"
  }
}

module "network" {
  source = "../../modules/network"

  name_prefix = local.name_prefix
  tags        = local.tags
}

module "k3s_node" {
  source = "../../modules/k3s-node"

  name_prefix       = local.name_prefix
  node_enabled      = var.node_enabled
  k3s_version       = var.k3s_version
  subnet_id         = module.network.subnet_id
  security_group_id = module.network.security_group_id
  tags              = local.tags
}
