# Plan-mode tests with mocked providers: no AWS credentials, nothing is created.
# They read the trust and permission policies straight from the planned values.

mock_provider "aws" {
  override_data {
    target = data.aws_caller_identity.current
    values = {
      account_id = "123456789012"
    }
  }
}

mock_provider "random" {
  override_resource {
    target          = random_id.state_bucket
    override_during = plan
    values = {
      hex = "0a1b2c3d"
    }
  }
}

variables {
  budget_email = "alerts@example.test"
}

run "trust_policies_pin_exact_subjects" {
  command = plan

  assert {
    condition = (
      jsondecode(aws_iam_role.github["gha-apply"].assume_role_policy).Statement[0].Condition.StringEquals["token.actions.githubusercontent.com:sub"]
      == ["repo:pdobesh@354404008/projekt41@1495127247:environment:prod"]
    )
    error_message = "gha-apply must trust only the environment prod of this repository."
  }

  assert {
    condition = (
      jsondecode(aws_iam_role.github["gha-cleanup"].assume_role_policy).Statement[0].Condition.StringEquals["token.actions.githubusercontent.com:sub"]
      == ["repo:pdobesh@354404008/projekt41@1495127247:environment:cleanup"]
    )
    error_message = "gha-cleanup must trust only the environment cleanup of this repository."
  }

  assert {
    condition = (
      toset(jsondecode(aws_iam_role.github["gha-plan"].assume_role_policy).Statement[0].Condition.StringEquals["token.actions.githubusercontent.com:sub"])
      == toset([
        "repo:pdobesh@354404008/projekt41@1495127247:pull_request",
        "repo:pdobesh@354404008/projekt41@1495127247:ref:refs/heads/main",
      ])
    )
    error_message = "gha-plan must trust only pull requests and main of this repository."
  }

  # The loops below list the three policies by key instead of iterating over
  # aws_iam_role.github: Terraform 1.17.0 crashes while printing a failed assertion that
  # references the whole resource collection (it carries deprecation marks).

  assert {
    condition = alltrue([
      for policy in [
        aws_iam_role.github["gha-plan"].assume_role_policy,
        aws_iam_role.github["gha-apply"].assume_role_policy,
        aws_iam_role.github["gha-cleanup"].assume_role_policy,
      ] :
      jsondecode(policy).Statement[0].Condition.StringEquals["token.actions.githubusercontent.com:aud"] == "sts.amazonaws.com"
    ])
    error_message = "Every role must check aud = sts.amazonaws.com."
  }

  assert {
    condition = alltrue(flatten([
      for policy in [
        aws_iam_role.github["gha-plan"].assume_role_policy,
        aws_iam_role.github["gha-apply"].assume_role_policy,
        aws_iam_role.github["gha-cleanup"].assume_role_policy,
        ] : [
        for subject in jsondecode(policy).Statement[0].Condition.StringEquals["token.actions.githubusercontent.com:sub"] :
        !strcontains(subject, "*") && !strcontains(subject, "?")
      ]
    ]))
    error_message = "No trusted subject may contain a wildcard."
  }

  assert {
    condition = alltrue([
      for policy in [
        aws_iam_role.github["gha-plan"].assume_role_policy,
        aws_iam_role.github["gha-apply"].assume_role_policy,
        aws_iam_role.github["gha-cleanup"].assume_role_policy,
      ] :
      endswith(jsondecode(policy).Statement[0].Principal.Federated, ":oidc-provider/token.actions.githubusercontent.com")
      && jsondecode(policy).Statement[0].Action == "sts:AssumeRoleWithWebIdentity"
      && length(jsondecode(policy).Statement) == 1
    ])
    error_message = "Each role must have exactly one statement: web identity from the GitHub OIDC provider."
  }
}

run "permissions_stay_least_privilege" {
  command = plan

  assert {
    condition = alltrue(flatten([
      for key, p in aws_iam_role_policy.pipeline : [
        for s in jsondecode(p.policy).Statement :
        s.Effect != "Allow" || length(setintersection(toset(flatten([try(s.Action, [])])), toset(["*", "iam:*", "sts:*", "s3:*", "organizations:*"]))) == 0
      ]
    ]))
    error_message = "No role may be allowed *, iam:*, sts:*, s3:* or organizations:*."
  }

  # The other checks read Action only; an Allow with NotAction or NotResource would slip
  # past them while granting almost everything.
  assert {
    condition = alltrue(flatten([
      for key, p in aws_iam_role_policy.pipeline : [
        for s in jsondecode(p.policy).Statement :
        s.Effect != "Allow" || (try(s.NotAction, null) == null && try(s.NotResource, null) == null)
      ]
    ]))
    error_message = "No Allow statement may use NotAction or NotResource."
  }

  # Allow-list, not deny-list: any action outside these exact names or prefixes fails,
  # so a wildcard such as "ec2:R*" cannot sneak in.
  assert {
    condition = alltrue(flatten([
      for key, p in aws_iam_role_policy.pipeline : [
        for s in jsondecode(p.policy).Statement : [
          for a in flatten([try(s.Action, [])]) :
          s.Effect != "Allow" || can(regex("^(ec2:Describe\\*|ec2:TerminateInstances|iam:(Get|List)[A-Za-z]+|ssm:GetParameters?|s3:(ListBucket|GetObject|PutObject|DeleteObject))$", a))
        ]
      ] if startswith(key, "gha-cleanup/")
    ]))
    error_message = "gha-cleanup may only read, terminate instances and write the state: no create, start or pass."
  }

  assert {
    condition = (
      jsondecode(aws_iam_role_policy.pipeline["gha-cleanup/terminate"].policy).Statement[0].Action == "ec2:TerminateInstances"
      && jsondecode(aws_iam_role_policy.pipeline["gha-cleanup/terminate"].policy).Statement[0].Condition.StringEquals["aws:ResourceTag/Project"] == "lab"
    )
    error_message = "gha-cleanup may terminate only instances tagged Project = lab."
  }

  assert {
    condition = alltrue(flatten([
      for key, p in aws_iam_role_policy.pipeline : [
        for s in jsondecode(p.policy).Statement : [
          for a in flatten([try(s.Action, [])]) :
          can(regex("^(ec2:Describe|iam:(Get|List)|ssm:GetParameter|s3:(GetObject|ListBucket)$)", a))
          || (contains(["s3:PutObject", "s3:DeleteObject"], a) && alltrue([for r in flatten([s.Resource]) : endswith(r, ".tflock")]))
        ]
      ] if startswith(key, "gha-plan/")
    ]))
    error_message = "gha-plan may only read, and write nothing but the state lock file."
  }

  assert {
    condition = alltrue([
      for sid in [
        "DenyCostlyResources",
        "DenyOtherInstanceTypes",
        "DenyDedicatedTenancy",
        "DenyAmisFromOtherOwners",
        "DenyStandaloneVolumes",
        "DenyInstancesWithoutImdsV2",
        "DenyImdsHopLimitAboveOne",
        "DenyLargeVolumes",
        "DenyUnencryptedVolumes",
        "DenyProvisionedIopsVolumeTypes",
        "DenyIopsAboveGp3Baseline",
        "DenyThroughputAboveGp3Baseline",
        "DenyInPlaceInstanceChanges",
        "DenyInboundRules",
        "DenyDiskCopiesAndSharing",
        "DenyAccountWideEc2Changes",
        "DenyIdentityAndAccountChanges",
        "DenyChangesToPipelineRoles",
      ] :
      contains([for s in jsondecode(aws_iam_role_policy.pipeline["gha-apply/guardrails"].policy).Statement : s.Sid if s.Effect == "Deny"], sid)
    ])
    error_message = "gha-apply must keep all its Deny guardrails."
  }

  assert {
    condition = alltrue([
      for action in ["ec2:AuthorizeSecurityGroupIngress", "ec2:ModifyInstanceMetadataOptions", "ec2:ModifyInstanceAttribute", "ec2:CreateNatGateway", "ec2:CreateVolume", "iam:CreateAccessKey"] :
      anytrue([
        for s in jsondecode(aws_iam_role_policy.pipeline["gha-apply/guardrails"].policy).Statement :
        s.Effect == "Deny" && contains(flatten([try(s.Action, [])]), action) && try(s.Condition, null) == null
      ])
    ])
    error_message = "gha-apply must be denied, without conditions, inbound rules, in-place instance changes, NAT gateways and access keys."
  }

  assert {
    condition = anytrue([
      for s in jsondecode(aws_iam_role_policy.pipeline["gha-apply/guardrails"].policy).Statement :
      s.Sid == "DenyAmisFromOtherOwners" && try(s.Condition.StringNotEquals["ec2:Owner"], []) == ["amazon", "099720109477"]
    ])
    error_message = "gha-apply may launch only AMIs whose ec2:Owner is amazon (which covers Canonical's Ubuntu AMIs) or Canonical's owner ID."
  }

  assert {
    condition = alltrue(flatten([
      for s in jsondecode(aws_iam_role_policy.pipeline["gha-apply/manage"].policy).Statement : [
        for r in flatten([s.Resource]) : !strcontains(r, "*")
      ] if startswith(flatten([s.Action])[0], "iam:")
    ]))
    error_message = "gha-apply may write only named IAM resources, no wildcards (a trust policy cannot be restricted by condition)."
  }

  assert {
    condition = alltrue(flatten([
      for s in jsondecode(aws_iam_role_policy.pipeline["gha-apply/manage"].policy).Statement : [
        for r in flatten([s.Resource]) : endswith(r, ":role/lab-node") || endswith(r, ":instance-profile/lab-node")
      ] if startswith(flatten([s.Action])[0], "iam:")
    ]))
    error_message = "gha-apply may write only the role and instance profile lab-node."
  }

  assert {
    condition = alltrue([
      for s in jsondecode(aws_iam_role_policy.pipeline["gha-apply/manage"].policy).Statement :
      try(s.Condition.StringEquals["aws:RequestedRegion"], "") == "eu-north-1"
      if s.Action == "ec2:*"
    ])
    error_message = "ec2:* for gha-apply must be limited to eu-north-1."
  }

  assert {
    condition = alltrue([
      for role in ["gha-plan", "gha-apply", "gha-cleanup"] :
      sum([for key, p in aws_iam_role_policy.pipeline : length(p.policy) if startswith(key, "${role}/")]) <= 10240
    ])
    error_message = "The inline policies of a role exceed the IAM limit of 10,240 characters together."
  }
}

run "state_bucket_is_private_encrypted_and_versioned" {
  command = plan

  assert {
    condition     = aws_s3_bucket.state.bucket == "projekt41-tfstate-0a1b2c3d"
    error_message = "The bucket name must be the repository name plus a random suffix."
  }

  assert {
    condition = alltrue([
      aws_s3_bucket_public_access_block.state.block_public_acls,
      aws_s3_bucket_public_access_block.state.block_public_policy,
      aws_s3_bucket_public_access_block.state.ignore_public_acls,
      aws_s3_bucket_public_access_block.state.restrict_public_buckets,
    ])
    error_message = "All four public access block settings must be on."
  }

  assert {
    condition     = aws_s3_bucket_versioning.state.versioning_configuration[0].status == "Enabled"
    error_message = "Versioning must be enabled."
  }

  assert {
    condition = (
      [for r in aws_s3_bucket_server_side_encryption_configuration.state.rule : r.apply_server_side_encryption_by_default[0].sse_algorithm]
      == ["AES256"]
    )
    error_message = "The bucket must use SSE-S3."
  }

  assert {
    condition = anytrue([
      for s in jsondecode(aws_s3_bucket_policy.state.policy).Statement :
      s.Effect == "Deny" && try(s.Condition.Bool["aws:SecureTransport"], "") == "false"
    ])
    error_message = "The bucket policy must deny requests without TLS."
  }
}

run "budget_alerts_at_5_10_25_usd" {
  command = plan

  assert {
    condition     = toset([for n in aws_budgets_budget.monthly.notification : n.threshold]) == toset([5, 10, 25])
    error_message = "Alerts must fire at 5, 10 and 25 USD."
  }

  assert {
    condition     = aws_budgets_budget.monthly.cost_types[0].include_credit == false
    error_message = "The budget must ignore credits, or it never fires on the free plan."
  }

  assert {
    condition     = aws_budgets_budget.monthly.limit_amount == "25"
    error_message = "The budget limit must be the highest threshold."
  }
}

run "rejects_invalid_budget_email" {
  command = plan

  variables {
    budget_email = "not-an-email"
  }

  expect_failures = [var.budget_email]
}

run "rejects_prefix_of_pipeline_roles" {
  command = plan

  variables {
    infra_name_prefix = "gha-infra"
  }

  expect_failures = [var.infra_name_prefix]
}

run "rejects_placeholder_budget_email" {
  command = plan

  variables {
    budget_email = "you@example.com"
  }

  expect_failures = [var.budget_email]
}

run "rejects_duplicate_budget_thresholds" {
  command = plan

  variables {
    budget_alert_thresholds_usd = [5, 5, 25]
  }

  expect_failures = [var.budget_alert_thresholds_usd]
}

run "rejects_empty_instance_type_list" {
  command = plan

  variables {
    allowed_instance_types = []
  }

  expect_failures = [var.allowed_instance_types]
}

run "rejects_marketplace_ami_owner" {
  command = plan

  variables {
    allowed_ami_owners = ["amazon", "aws-marketplace"]
  }

  expect_failures = [var.allowed_ami_owners]
}

run "bucket_name_is_s3_safe_for_any_repo_name" {
  command = plan

  variables {
    github_repo = "_My.Repo_Name"
  }

  assert {
    condition     = aws_s3_bucket.state.bucket == "my-repo-name-tfstate-0a1b2c3d"
    error_message = "Upper case, \"_\" and \".\" from the repository name must become an S3-safe bucket name."
  }
}

run "bucket_name_stays_within_63_characters" {
  command = plan

  variables {
    github_repo = "a-very-long-repository-name-that-goes-well-beyond-the-s3-limit"
  }

  assert {
    condition     = can(regex("^[a-z0-9][a-z0-9-]{1,61}[a-z0-9]$", aws_s3_bucket.state.bucket))
    error_message = "The bucket name must be a valid S3 name of at most 63 characters."
  }
}

run "outputs_with_account_id_or_bucket_name_are_sensitive" {
  command = plan

  assert {
    condition     = issensitive(output.account_id) && issensitive(output.state_bucket_name) && issensitive(output.role_arns)
    error_message = "account_id, state_bucket_name and role_arns must be sensitive, so that an apply or a plain terraform output shows <sensitive> instead of the value."
  }
}
