# Permissions of the three pipeline roles, as inline policies.
#
# Built with jsonencode instead of aws_iam_policy_document so that tests/ can read
# them in plan mode without AWS credentials.
#
# Broad statements, each on purpose:
#   - "ec2:Describe*" on "*": Describe actions do not support resource-level permissions.
#     Limited to var.region.
#   - "ec2:*" on "*" for gha-apply: EC2 has no workable per-resource split for creating a
#     VPC, subnet, route table, security group and instance from nothing. Limited to
#     var.region and narrowed by the Deny statements in "guardrails".
#   - "s3:ListBucket" on the state bucket without a prefix condition: the backend lists
#     the bucket during init; the bucket holds only this state.

locals {
  in_region = { StringEquals = { "aws:RequestedRegion" = var.region } }

  # --- state: read and lock (all roles), write (apply and cleanup) ---------------------

  state_lock_statements = [
    {
      Sid      = "StateBucketList"
      Effect   = "Allow"
      Action   = "s3:ListBucket"
      Resource = local.state_bucket_arn
    },
    {
      Sid      = "StateRead"
      Effect   = "Allow"
      Action   = "s3:GetObject"
      Resource = local.state_object_arn
    },
    {
      # use_lockfile creates and removes <key>.tflock next to the state.
      Sid      = "StateLockFile"
      Effect   = "Allow"
      Action   = ["s3:GetObject", "s3:PutObject", "s3:DeleteObject"]
      Resource = local.lock_object_arn
    },
  ]

  state_write_statements = [
    {
      Sid      = "StateWrite"
      Effect   = "Allow"
      Action   = "s3:PutObject"
      Resource = local.state_object_arn
    },
  ]

  # --- read what infra/ manages (all roles; refresh needs it) ---------------------------

  read_statements = [
    {
      Sid       = "Ec2ReadInRegion"
      Effect    = "Allow"
      Action    = "ec2:Describe*"
      Resource  = "*"
      Condition = local.in_region
    },
    {
      Sid    = "IamReadInfraRoles"
      Effect = "Allow"
      Action = [
        "iam:GetRole",
        "iam:GetRolePolicy",
        "iam:ListRolePolicies",
        "iam:ListAttachedRolePolicies",
        "iam:ListInstanceProfilesForRole",
        "iam:GetInstanceProfile",
      ]
      Resource = [local.infra_role_arn, local.infra_profile_arn]
    },
    {
      # Public parameter with the current Ubuntu LTS AMI ID.
      Sid      = "SsmReadUbuntuAmiParameter"
      Effect   = "Allow"
      Action   = ["ssm:GetParameter", "ssm:GetParameters"]
      Resource = "arn:aws:ssm:${var.region}::parameter/aws/service/canonical/ubuntu/*"
    },
  ]

  # --- gha-apply: change what infra/ manages --------------------------------------------

  apply_statements = [
    {
      Sid       = "Ec2ManageInRegion"
      Effect    = "Allow"
      Action    = "ec2:*"
      Resource  = "*"
      Condition = local.in_region
    },
    {
      Sid    = "IamManageInfraRolesAndProfiles"
      Effect = "Allow"
      Action = [
        "iam:CreateRole",
        "iam:DeleteRole",
        "iam:UpdateRole",
        "iam:UpdateRoleDescription",
        "iam:UpdateAssumeRolePolicy",
        "iam:TagRole",
        "iam:UntagRole",
        "iam:CreateInstanceProfile",
        "iam:DeleteInstanceProfile",
        "iam:TagInstanceProfile",
        "iam:UntagInstanceProfile",
        "iam:AddRoleToInstanceProfile",
        "iam:RemoveRoleFromInstanceProfile",
      ]
      Resource = [local.infra_role_arn, local.infra_profile_arn]
    },
    {
      # The node role gets AmazonSSMManagedInstanceCore and nothing else, so a lab-* role
      # can never be given more power than the SSM agent needs.
      Sid       = "IamAttachOnlySsmCore"
      Effect    = "Allow"
      Action    = ["iam:AttachRolePolicy", "iam:DetachRolePolicy"]
      Resource  = local.infra_role_arn
      Condition = { ArnEquals = { "iam:PolicyARN" = "arn:aws:iam::aws:policy/AmazonSSMManagedInstanceCore" } }
    },
    {
      Sid       = "PassInfraRolesToEc2Only"
      Effect    = "Allow"
      Action    = "iam:PassRole"
      Resource  = local.infra_role_arn
      Condition = { StringEquals = { "iam:PassedToService" = "ec2.amazonaws.com" } }
    },
  ]

  # --- gha-apply: guardrails (explicit Deny wins over every Allow) ----------------------

  guardrail_statements = [
    {
      # Long-term or always-on costs. The design has no NAT gateway and no Elastic IP.
      Sid    = "DenyCostCommitments"
      Effect = "Deny"
      Action = [
        "ec2:PurchaseReservedInstancesOffering",
        "ec2:PurchaseHostReservation",
        "ec2:PurchaseScheduledInstances",
        "ec2:PurchaseCapacityBlock",
        "ec2:CreateCapacityReservation",
        "ec2:AllocateHosts",
        "ec2:CreateNatGateway",
        "ec2:AllocateAddress",
        "ec2:RequestSpotFleet",
        "ec2:RequestSpotInstances",
        "ec2:CreateFleet",
      ]
      Resource = "*"
    },
    {
      Sid       = "DenyOtherInstanceTypes"
      Effect    = "Deny"
      Action    = "ec2:RunInstances"
      Resource  = "arn:aws:ec2:*:*:instance/*"
      Condition = { StringNotEquals = { "ec2:InstanceType" = var.allowed_instance_types } }
    },
    {
      Sid       = "DenyLargeVolumes"
      Effect    = "Deny"
      Action    = ["ec2:RunInstances", "ec2:CreateVolume"]
      Resource  = "arn:aws:ec2:*:*:volume/*"
      Condition = { NumericGreaterThan = { "ec2:VolumeSize" = tostring(var.max_volume_size_gb) } }
    },
    {
      # No users, keys, policies or identity providers; no account or billing changes.
      Sid    = "DenyIdentityAndAccountChanges"
      Effect = "Deny"
      Action = [
        "iam:CreateUser",
        "iam:CreateAccessKey",
        "iam:CreateLoginProfile",
        "iam:UpdateLoginProfile",
        "iam:CreateGroup",
        "iam:CreatePolicy",
        "iam:CreatePolicyVersion",
        "iam:SetDefaultPolicyVersion",
        "iam:PutRolePolicy",
        "iam:PutUserPolicy",
        "iam:PutGroupPolicy",
        "iam:PutRolePermissionsBoundary",
        "iam:DeleteRolePermissionsBoundary",
        "iam:CreateOpenIDConnectProvider",
        "iam:DeleteOpenIDConnectProvider",
        "iam:UpdateOpenIDConnectProviderThumbprint",
        "iam:AddClientIDToOpenIDConnectProvider",
        "iam:RemoveClientIDFromOpenIDConnectProvider",
        "organizations:*",
        "account:*",
        "billing:*",
        "budgets:*",
      ]
      Resource = "*"
    },
    {
      # The pipeline must never change its own roles.
      Sid       = "DenyChangesToPipelineRoles"
      Effect    = "Deny"
      NotAction = ["iam:Get*", "iam:List*"]
      Resource  = local.pipeline_role_arn
    },
  ]

  # --- gha-cleanup: switch the node off, nothing else -----------------------------------

  cleanup_statements = [
    {
      Sid       = "TerminateTaggedInstancesOnly"
      Effect    = "Allow"
      Action    = "ec2:TerminateInstances"
      Resource  = "arn:aws:ec2:${var.region}:${local.account_id}:instance/*"
      Condition = { StringEquals = { "aws:ResourceTag/Project" = var.project_tag } }
    },
    {
      # Not needed for least privilege (nothing allows these), but it makes the intent
      # explicit and survives a mistaken Allow added later.
      Sid    = "DenyCreatingAnything"
      Effect = "Deny"
      Action = [
        "ec2:RunInstances",
        "ec2:StartInstances",
        "ec2:Create*",
        "ec2:Allocate*",
        "ec2:Import*",
        "ec2:Request*",
        "ec2:Purchase*",
        "iam:Create*",
        "iam:Put*",
        "iam:Attach*",
        "iam:Add*",
        "iam:Update*",
        "iam:PassRole",
      ]
      Resource = "*"
    },
  ]

  # --- role/policy-name => statements ---------------------------------------------------

  role_policy_statements = {
    "gha-plan/state"        = local.state_lock_statements
    "gha-plan/read"         = local.read_statements
    "gha-apply/state"       = concat(local.state_lock_statements, local.state_write_statements)
    "gha-apply/read"        = local.read_statements
    "gha-apply/manage"      = local.apply_statements
    "gha-apply/guardrails"  = local.guardrail_statements
    "gha-cleanup/state"     = concat(local.state_lock_statements, local.state_write_statements)
    "gha-cleanup/read"      = local.read_statements
    "gha-cleanup/terminate" = local.cleanup_statements
  }

  role_policy_documents = {
    for key, statements in local.role_policy_statements :
    key => jsonencode({ Version = "2012-10-17", Statement = statements })
  }
}

resource "aws_iam_role_policy" "pipeline" {
  for_each = local.role_policy_documents

  role   = aws_iam_role.github[split("/", each.key)[0]].name
  name   = split("/", each.key)[1]
  policy = each.value
}
