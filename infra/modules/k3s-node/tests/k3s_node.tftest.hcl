# Plan-mode tests with a mocked provider: no AWS credentials, nothing is created.
# The AMI parameter is mocked; IDs are unknown in such a plan, so the assertions read only
# values set in the code.

mock_provider "aws" {
  override_data {
    target = data.aws_ssm_parameter.ubuntu
    values = {
      insecure_value = "ami-0123456789abcdef0"
    }
  }
}

variables {
  k3s_version       = "v1.37.3+k3s1"
  subnet_id         = "subnet-0123456789abcdef0"
  security_group_id = "sg-0123456789abcdef0"
  tags = {
    Project = "lab"
  }
}

run "node_on_meets_the_apply_guardrails" {
  command = plan

  variables {
    node_enabled = true
  }

  assert {
    condition     = length(aws_instance.this) == 1
    error_message = "node_enabled = true must plan exactly one instance."
  }

  assert {
    condition     = aws_instance.this[0].metadata_options[0].http_tokens == "required"
    error_message = "The node must require IMDSv2 (gha-apply denies anything else)."
  }

  assert {
    condition     = aws_instance.this[0].metadata_options[0].http_put_response_hop_limit == 1
    error_message = "The metadata hop limit must be 1."
  }

  assert {
    condition     = aws_instance.this[0].root_block_device[0].encrypted == true
    error_message = "The root volume must be encrypted."
  }

  assert {
    condition     = aws_instance.this[0].root_block_device[0].volume_type == "gp3"
    error_message = "The root volume must be gp3."
  }

  assert {
    condition     = aws_instance.this[0].root_block_device[0].volume_size == 30 && aws_instance.this[0].root_block_device[0].delete_on_termination
    error_message = "The root volume must be 30 GiB and go away with the instance."
  }

  assert {
    condition     = aws_instance.this[0].instance_type == "m7i-flex.large"
    error_message = "m7i-flex.large is the only instance type gha-apply may launch."
  }

  assert {
    condition     = aws_instance.this[0].ami == "ami-0123456789abcdef0"
    error_message = "The AMI must come from Canonical's SSM parameter."
  }

  assert {
    condition     = aws_instance.this[0].iam_instance_profile == "lab-node"
    error_message = "The node must use the instance profile lab-node."
  }

  assert {
    condition     = aws_instance.this[0].subnet_id == var.subnet_id && toset(aws_instance.this[0].vpc_security_group_ids) == toset([var.security_group_id])
    error_message = "The node must use the given subnet and only the given security group."
  }
}

run "node_is_tagged_for_the_reaper" {
  command = plan

  variables {
    node_enabled = true
  }

  assert {
    condition     = aws_instance.this[0].tags["Project"] == "lab" && aws_instance.this[0].volume_tags["Project"] == "lab"
    error_message = "The instance and its root volume must carry the Project tag: gha-cleanup terminates only tagged instances."
  }
}

run "user_data_installs_the_pinned_k3s" {
  command = plan

  variables {
    node_enabled = true
  }

  assert {
    condition     = strcontains(aws_instance.this[0].user_data, "INSTALL_K3S_VERSION='v1.37.3+k3s1'")
    error_message = "user_data must install exactly the pinned k3s version."
  }

  assert {
    condition     = strcontains(aws_instance.this[0].user_data, "https://raw.githubusercontent.com/k3s-io/k3s/v1.37.3%2Bk3s1/install.sh")
    error_message = "user_data must take the installer from the same release tag."
  }

  assert {
    condition     = strcontains(aws_instance.this[0].user_data, "--disable traefik --disable servicelb")
    error_message = "Traefik and the service load balancer are out of scope and must stay disabled."
  }

  assert {
    condition     = aws_instance.this[0].user_data_replace_on_change
    error_message = "A user_data change must replace the node, never change it in place."
  }
}

run "node_off_by_default" {
  command = plan

  assert {
    condition     = length(aws_instance.this) == 0
    error_message = "Without node_enabled = true there must be no instance."
  }

  assert {
    condition     = output.instance_id == null
    error_message = "instance_id must be null while the node is off."
  }
}

run "node_role_is_lab_node_for_ec2_with_ssm_only" {
  command = plan

  assert {
    condition     = aws_iam_role.node.name == "lab-node" && aws_iam_instance_profile.node.name == "lab-node"
    error_message = "The role and the instance profile must be named lab-node, the only name gha-apply may write."
  }

  assert {
    condition = (
      length(jsondecode(aws_iam_role.node.assume_role_policy).Statement) == 1
      && jsondecode(aws_iam_role.node.assume_role_policy).Statement[0].Principal == { Service = "ec2.amazonaws.com" }
      && jsondecode(aws_iam_role.node.assume_role_policy).Statement[0].Action == "sts:AssumeRole"
    )
    error_message = "Only EC2 may assume the node role."
  }

  assert {
    condition     = aws_iam_role_policy_attachment.ssm_core.policy_arn == "arn:aws:iam::aws:policy/AmazonSSMManagedInstanceCore" && aws_iam_role_policy_attachment.ssm_core.role == "lab-node"
    error_message = "The node role gets AmazonSSMManagedInstanceCore, the only policy gha-apply may attach."
  }

  assert {
    condition     = aws_iam_instance_profile.node.role == "lab-node"
    error_message = "The instance profile must hold the node role."
  }
}

run "rejects_a_release_candidate" {
  command = plan

  variables {
    k3s_version = "v1.37.4-rc3+k3s1"
  }

  expect_failures = [var.k3s_version]
}

run "rejects_tags_without_project" {
  command = plan

  variables {
    tags = {
      Environment = "lab"
    }
  }

  expect_failures = [var.tags]
}

run "rejects_the_pipeline_role_prefix" {
  command = plan

  variables {
    name_prefix = "gha-lab"
  }

  expect_failures = [var.name_prefix]
}
