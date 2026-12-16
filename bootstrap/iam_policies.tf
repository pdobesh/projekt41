# Permissions of the three pipeline roles, as inline policies.
#
# Built with jsonencode instead of aws_iam_policy_document so that tests/ can read
# them in plan mode without AWS credentials.
#
# Every statement whose Resource is broader than one resource ("*", or a wildcard in
# the ARN) has a comment above it with the reason (PLAN.md, Phase 7). The broad Allow
# statements:
#   - "ec2:Describe*" on "*" for all roles: Describe actions mostly support no
#     resource-level permissions. Limited to var.region.
#   - "ec2:*" on "*" for gha-apply: EC2 has no workable per-resource split for creating a
#     VPC, subnet, route table, security group and instance from nothing. Limited to
#     var.region and narrowed by the Deny statements in "guardrails". Those are a list of
#     known risky actions, not an allow-list: an EC2 action they do not name is allowed.
#   - the IAM read actions on every <prefix>-* role and instance profile, and the SSM read
#     on Canonical's Ubuntu parameters: read-only, and no secret behind them.
#   - ec2:TerminateInstances for gha-cleanup on any instance in var.region that carries
#     the lab's Project tag: the node gets a new ID every session.
# The Deny statements are broad on purpose: a Deny only takes permissions away, so the
# wider its Resource, the stricter it is.

locals {
  in_region = { StringEquals = { "aws:RequestedRegion" = var.region } }

  # --- state: read and lock (all roles), write (apply and cleanup) ---------------------

  state_lock_statements = [
    {
      # One resource, but without a prefix condition: the S3 backend lists the bucket
      # during init. The bucket holds only this state.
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
      # Resource "*": the Describe actions a refresh calls mostly support no
      # resource-level permissions, so they cannot name the lab's resources. Limited to
      # var.region. They read metadata only, but that includes an instance's user_data,
      # so nothing secret may ever go into it (bootstrap/README.md, "Accepted risks").
      Sid       = "Ec2ReadInRegion"
      Effect    = "Allow"
      Action    = "ec2:Describe*"
      Resource  = "*"
      Condition = local.in_region
    },
    {
      # Every <prefix>-* role and instance profile, not only lab-node. Get and List show
      # trust policies, policy names and tags, nothing secret. The prefix keeps this read
      # policy unchanged when infra/ adds another <prefix>-* role; write access stays on
      # lab-node alone (IamManageNodeRoleAndProfile), and the gha-* roles are outside it.
      Sid    = "IamReadInfraRoles"
      Effect = "Allow"
      Action = [
        "iam:GetRole",
        "iam:GetRolePolicy",
        "iam:ListRolePolicies",
        "iam:ListAttachedRolePolicies",
        "iam:ListInstanceProfilesForRole",
        "iam:ListRoleTags",
        "iam:GetInstanceProfile",
        "iam:ListInstanceProfileTags",
      ]
      Resource = [local.infra_role_arn, local.infra_profile_arn]
    },
    {
      # Public parameter with the current Ubuntu LTS AMI ID. The wildcard covers every
      # Ubuntu parameter that Canonical publishes in var.region, not only the 24.04 amd64
      # one that k3s-node reads: public data that any AWS account can read. Another release
      # or architecture then changes infra/ only, not bootstrap/.
      Sid      = "SsmReadUbuntuAmiParameter"
      Effect   = "Allow"
      Action   = ["ssm:GetParameter", "ssm:GetParameters"]
      Resource = "arn:aws:ssm:${var.region}::parameter/aws/service/canonical/ubuntu/*"
    },
  ]

  # --- gha-apply: change what infra/ manages --------------------------------------------

  apply_statements = [
    {
      # The one broad Allow that changes anything: every EC2 action on Resource "*". EC2
      # has no workable per-resource split for creating a VPC, subnet, route table,
      # security group and instance from nothing. Limited to var.region and narrowed by the
      # Deny statements in "guardrails" below. Those name the risky actions known today, so
      # an EC2 action they do not name is allowed; an allow-list of the actions Terraform
      # calls would be stricter (bootstrap/README.md, "Accepted risks").
      Sid       = "Ec2ManageInRegion"
      Effect    = "Allow"
      Action    = "ec2:*"
      Resource  = "*"
      Condition = local.in_region
    },
    {
      # IAM has no condition key for the trust policy of a role being created, so the
      # pipeline could write any trust policy into a role it may create. It may therefore
      # create exactly one role and one instance profile, by name. Both are in the infra/
      # state, so the weekly drift check shows a changed trust policy, and no other
      # <prefix>-* role can exist unnoticed. UpdateAssumeRolePolicy is not allowed: a
      # changed trust policy means replacing the role.
      Sid    = "IamManageNodeRoleAndProfile"
      Effect = "Allow"
      Action = [
        "iam:CreateRole",
        "iam:DeleteRole",
        "iam:UpdateRole",
        "iam:UpdateRoleDescription",
        "iam:TagRole",
        "iam:UntagRole",
        "iam:CreateInstanceProfile",
        "iam:DeleteInstanceProfile",
        "iam:TagInstanceProfile",
        "iam:UntagInstanceProfile",
        "iam:AddRoleToInstanceProfile",
        "iam:RemoveRoleFromInstanceProfile",
      ]
      Resource = [local.node_role_arn, local.node_profile_arn]
    },
    {
      # The node role gets AmazonSSMManagedInstanceCore and nothing else, so it can never
      # be given more power than the SSM agent needs.
      Sid       = "IamAttachOnlySsmCore"
      Effect    = "Allow"
      Action    = ["iam:AttachRolePolicy", "iam:DetachRolePolicy"]
      Resource  = local.node_role_arn
      Condition = { ArnEquals = { "iam:PolicyARN" = "arn:aws:iam::aws:policy/AmazonSSMManagedInstanceCore" } }
    },
    {
      Sid       = "PassNodeRoleToEc2Only"
      Effect    = "Allow"
      Action    = "iam:PassRole"
      Resource  = local.node_role_arn
      Condition = { StringEquals = { "iam:PassedToService" = "ec2.amazonaws.com" } }
    },
  ]

  # --- gha-apply: guardrails (explicit Deny wins over every Allow) ----------------------
  #
  # A Deny only takes permissions away, so the wider its Resource, the stricter it is.
  #   - A Deny without a condition uses Resource "*": it holds for every resource the
  #     action can touch, also for resources that do not exist yet.
  #   - A Deny with a condition key of one resource type names only that type
  #     (instance/*, volume/*, image/*), in every Region. RunInstances is authorized
  #     against several resources at once (instance, volume, image, subnet, network
  #     interface, security group), and a key such as ec2:InstanceType exists only on one
  #     of them. A negated operator (StringNotEquals) is true when the key is missing, so
  #     on "*" such a Deny would match the other resources and deny every launch.

  guardrail_statements = [
    {
      # Commitments and always-on network costs. The design has none of these: no NAT
      # gateway, no Elastic IP, no endpoints, no VPN, no peering. Resource "*": the
      # resources these actions would create do not exist yet.
      Sid    = "DenyCostlyResources"
      Effect = "Deny"
      Action = [
        "ec2:PurchaseReservedInstancesOffering",
        "ec2:PurchaseHostReservation",
        "ec2:PurchaseScheduledInstances",
        "ec2:PurchaseCapacityBlock",
        "ec2:CreateCapacityReservation",
        "ec2:CreateCapacityReservationFleet",
        "ec2:AllocateHosts",
        "ec2:RequestSpotFleet",
        "ec2:RequestSpotInstances",
        "ec2:CreateFleet",
        "ec2:CreateNatGateway",
        "ec2:AllocateAddress",
        "ec2:CreateVpcEndpoint",
        "ec2:CreateTransitGateway",
        "ec2:CreateVpnGateway",
        "ec2:CreateVpnConnection",
        "ec2:CreateClientVpnEndpoint",
        "ec2:CreateVpcPeeringConnection",
        "ec2:CreateTrafficMirrorSession",
        "ec2:CreateIpam",
        "ec2:CreateVerifiedAccessInstance",
        "ec2:CreateRouteServer",
        "ec2:CreateRouteServerEndpoint",
      ]
      Resource = "*"
    },
    {
      # Cost: only the instance types of the design (var.allowed_instance_types). The key
      # exists only on the instance, hence instance/* and not "*".
      Sid       = "DenyOtherInstanceTypes"
      Effect    = "Deny"
      Action    = "ec2:RunInstances"
      Resource  = "arn:aws:ec2:*:*:instance/*"
      Condition = { StringNotEquals = { "ec2:InstanceType" = var.allowed_instance_types } }
    },
    {
      # Dedicated instances and hosts add hourly fees. The tenancy is a key of the
      # instance, hence instance/*.
      Sid       = "DenyDedicatedTenancy"
      Effect    = "Deny"
      Action    = "ec2:RunInstances"
      Resource  = "arn:aws:ec2:*:*:instance/*"
      Condition = { StringEquals = { "ec2:Tenancy" = ["dedicated", "host"] } }
    },
    {
      # No Marketplace AMIs (they can bill per hour) and no AMIs from other accounts. EC2
      # reports ec2:Owner = "amazon", not Canonical's owner ID, for an AMI with the owner
      # alias amazon, and Canonical's Ubuntu AMIs carry that alias. The first RunInstances
      # in Phase 5 was denied here until "amazon" was allowed (decoded authorization
      # message). The key cannot tell Canonical from Amazon and the other providers with
      # that alias. ec2:Owner describes the image, hence image/* and not "*".
      Sid       = "DenyAmisFromOtherOwners"
      Effect    = "Deny"
      Action    = "ec2:RunInstances"
      Resource  = "arn:aws:ec2:*::image/*"
      Condition = { StringNotEquals = { "ec2:Owner" = var.allowed_ami_owners } }
    },
    {
      # AWS example policy "Require the use of IMDSv2": the metadata service answers only
      # requests with a session token. The key exists only on the instance.
      Sid       = "DenyInstancesWithoutImdsV2"
      Effect    = "Deny"
      Action    = "ec2:RunInstances"
      Resource  = "arn:aws:ec2:*:*:instance/*"
      Condition = { StringNotEquals = { "ec2:MetadataHttpTokens" = "required" } }
    },
    {
      # Hop limit 1: a pod that is not on the host network gets no metadata token
      # (PLAN.md, section 10, issue 10). The key exists only on the instance.
      Sid       = "DenyImdsHopLimitAboveOne"
      Effect    = "Deny"
      Action    = "ec2:RunInstances"
      Resource  = "arn:aws:ec2:*:*:instance/*"
      Condition = { NumericGreaterThan = { "ec2:MetadataHttpPutResponseHopLimit" = "1" } }
    },
    {
      # Cost: EBS bills per GiB and month, and the node needs at most
      # var.max_volume_size_gb. The size is a key of the volume, hence volume/*, for the
      # root volume of RunInstances and for CreateVolume alike.
      Sid       = "DenyLargeVolumes"
      Effect    = "Deny"
      Action    = ["ec2:RunInstances", "ec2:CreateVolume"]
      Resource  = "arn:aws:ec2:*:*:volume/*"
      Condition = { NumericGreaterThan = { "ec2:VolumeSize" = tostring(var.max_volume_size_gb) } }
    },
    {
      # The only disk is the node's root volume, created by RunInstances. Resource "*":
      # no volume may be created or attached, whatever its settings.
      Sid      = "DenyStandaloneVolumes"
      Effect   = "Deny"
      Action   = ["ec2:CreateVolume", "ec2:AttachVolume"]
      Resource = "*"
    },
    {
      # The node's disk is encrypted at rest. ec2:Encrypted is a key of the volume, hence
      # volume/*.
      Sid       = "DenyUnencryptedVolumes"
      Effect    = "Deny"
      Action    = ["ec2:RunInstances", "ec2:CreateVolume"]
      Resource  = "arn:aws:ec2:*:*:volume/*"
      Condition = { Bool = { "ec2:Encrypted" = "false" } }
    },
    {
      # Provisioned IOPS and gp3 performance above the free baseline are billed extra.
      # This and the next two statements use keys of the volume, hence volume/*.
      Sid       = "DenyProvisionedIopsVolumeTypes"
      Effect    = "Deny"
      Action    = ["ec2:RunInstances", "ec2:CreateVolume"]
      Resource  = "arn:aws:ec2:*:*:volume/*"
      Condition = { StringEquals = { "ec2:VolumeType" = ["io1", "io2"] } }
    },
    {
      # gp3 includes 3000 IOPS; more is billed (see the statement above).
      Sid       = "DenyIopsAboveGp3Baseline"
      Effect    = "Deny"
      Action    = ["ec2:RunInstances", "ec2:CreateVolume"]
      Resource  = "arn:aws:ec2:*:*:volume/*"
      Condition = { NumericGreaterThan = { "ec2:VolumeIops" = "3000" } }
    },
    {
      # gp3 includes 125 MiB/s; more is billed (see above).
      Sid       = "DenyThroughputAboveGp3Baseline"
      Effect    = "Deny"
      Action    = ["ec2:RunInstances", "ec2:CreateVolume"]
      Resource  = "arn:aws:ec2:*:*:volume/*"
      Condition = { NumericGreaterThan = { "ec2:VolumeThroughput" = "125" } }
    },
    {
      # The node is replaced, never changed in place: node_enabled defaults to false, so
      # every apply from main and every reaper run removes it. Denying in-place changes
      # closes the ways around the RunInstances checks above (another instance type, a
      # bigger or faster volume, weaker metadata options). The EC2 reference does not say
      # whether the condition keys of these actions carry the new or the current value,
      # so they are denied outright instead of by condition, on every instance and volume.
      Sid    = "DenyInPlaceInstanceChanges"
      Effect = "Deny"
      Action = [
        "ec2:ModifyInstanceAttribute",
        "ec2:ModifyInstanceMetadataOptions",
        "ec2:ModifyInstancePlacement",
        "ec2:ModifyVolume",
        "ec2:StopInstances",
      ]
      Resource = "*"
    },
    {
      # The design has no inbound rules at all. ModifySecurityGroupRules could turn the
      # default security group's self-reference into an open rule. It edits egress rules
      # too, so infra/ writes egress inline in aws_security_group (the provider changes
      # inline rules with Revoke/Authorize), not as aws_vpc_security_group_egress_rule.
      # Resource "*": every security group, the VPC's default one included.
      Sid      = "DenyInboundRules"
      Effect   = "Deny"
      Action   = ["ec2:AuthorizeSecurityGroupIngress", "ec2:ModifySecurityGroupRules"]
      Resource = "*"
    },
    {
      # Images and snapshots could copy the node's disk or share it with another account.
      # Resource "*": no copy of any disk, and no sharing of any image or snapshot.
      Sid    = "DenyDiskCopiesAndSharing"
      Effect = "Deny"
      Action = [
        "ec2:CreateSnapshot",
        "ec2:CreateSnapshots",
        "ec2:CopySnapshot",
        "ec2:ModifySnapshotAttribute",
        "ec2:CreateImage",
        "ec2:CopyImage",
        "ec2:ModifyImageAttribute",
        "ec2:ExportImage",
        "ec2:CreateInstanceExportTask",
        "ec2:CreateStoreImageTask",
      ]
      Resource = "*"
    },
    {
      # Settings of the whole account, which other projects in it share: EBS encryption
      # by default and its key, block public access for snapshots and images, the serial
      # console. A setting of the account has no resource of its own, hence "*".
      Sid    = "DenyAccountWideEc2Changes"
      Effect = "Deny"
      Action = [
        "ec2:DisableEbsEncryptionByDefault",
        "ec2:ModifyEbsDefaultKmsKeyId",
        "ec2:ResetEbsDefaultKmsKeyId",
        "ec2:DisableSnapshotBlockPublicAccess",
        "ec2:DisableImageBlockPublicAccess",
        "ec2:EnableSerialConsoleAccess",
      ]
      Resource = "*"
    },
    {
      # No users, keys, policies or identity providers; no account or billing changes.
      # Resource "*": for every user, group, role, policy and provider, also for those
      # that do not exist yet.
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
      # The pipeline must never change its own roles. role/gha-* covers all three and any
      # later one, so no role with that prefix can be created either.
      Sid       = "DenyChangesToPipelineRoles"
      Effect    = "Deny"
      NotAction = ["iam:Get*", "iam:List*"]
      Resource  = local.pipeline_role_arn
    },
  ]

  # --- gha-cleanup: switch the node off, nothing else -----------------------------------

  cleanup_statements = [
    {
      # Any instance in var.region, because the node gets a new ID every session and
      # cannot be named. The tag condition limits it to the lab's instances: the IAM
      # policy simulator allowed the call only with Project = lab (PLAN.md, Phase 6).
      Sid       = "TerminateTaggedInstancesOnly"
      Effect    = "Allow"
      Action    = "ec2:TerminateInstances"
      Resource  = "arn:aws:ec2:${var.region}:${local.account_id}:instance/*"
      Condition = { StringEquals = { "aws:ResourceTag/Project" = var.project_tag } }
    },
    {
      # Not needed for least privilege (nothing allows these), but it makes the intent
      # explicit and survives a mistaken Allow added later. Resource "*": nothing at all.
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
  # gha-cleanup writes the state because the reaper runs terraform apply with
  # node_enabled = false, and the apply records the removed instance.
  # IAM limit: all inline policies of one role together at most 10,240 characters
  # (tests/ checks it).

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
