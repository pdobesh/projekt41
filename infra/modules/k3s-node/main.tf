# One k3s node that exists only while node_enabled is true (count 0 or 1). It is always
# created and destroyed, never changed in place: gha-apply is denied
# ModifyInstanceAttribute, ModifyInstanceMetadataOptions, ModifyVolume and StopInstances.
#
# The role and instance profile are not under count. They cost nothing and stay in the
# state, so the weekly drift check watches the role's trust policy.

locals {
  name = "${var.name_prefix}-node"

  # The only policy gha-apply may attach to the node role: what the SSM agent needs.
  ssm_core_policy_arn = "arn:aws:iam::aws:policy/AmazonSSMManagedInstanceCore"
}

# Current Ubuntu 24.04 LTS AMI from Canonical's public parameter: no hard-coded AMI ID,
# and the SSM agent is preinstalled.
data "aws_ssm_parameter" "ubuntu" {
  name = "/aws/service/canonical/ubuntu/server/24.04/stable/current/amd64/hvm/ebs-gp3/ami-id"
}

resource "aws_iam_role" "node" {
  name        = local.name
  description = "k3s lab node: SSM Session Manager only"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect    = "Allow"
        Principal = { Service = "ec2.amazonaws.com" }
        Action    = "sts:AssumeRole"
      },
    ]
  })

  tags = merge(var.tags, { Name = local.name })
}

resource "aws_iam_role_policy_attachment" "ssm_core" {
  role       = aws_iam_role.node.name
  policy_arn = local.ssm_core_policy_arn
}

resource "aws_iam_instance_profile" "node" {
  name = local.name
  role = aws_iam_role.node.name

  tags = merge(var.tags, { Name = local.name })
}

resource "aws_instance" "this" {
  count = var.node_enabled ? 1 : 0

  ami                    = data.aws_ssm_parameter.ubuntu.insecure_value
  instance_type          = "m7i-flex.large"
  subnet_id              = var.subnet_id
  vpc_security_group_ids = [var.security_group_id]
  iam_instance_profile   = aws_iam_instance_profile.node.name

  # IMDSv2 only. Hop limit 1: pods that are not on the host network get no metadata token.
  metadata_options {
    http_endpoint               = "enabled"
    http_tokens                 = "required"
    http_put_response_hop_limit = 1
  }

  # gp3 at its baseline IOPS and throughput (no extra charge), within gha-apply's 30 GiB limit.
  root_block_device {
    volume_type           = "gp3"
    volume_size           = 30
    encrypted             = true
    delete_on_termination = true
  }

  # Anyone who can run a plan (every pull request) can read user_data: never put a secret
  # in it. The k3s token is generated on the node.
  user_data = templatefile("${path.module}/user_data.sh.tftpl", {
    k3s_version = var.k3s_version
  })
  user_data_replace_on_change = true

  volume_tags = merge(var.tags, { Name = local.name })
  tags        = merge(var.tags, { Name = local.name })

  lifecycle {
    # A newer Ubuntu AMI is used from the next session on; it never replaces a running node.
    ignore_changes = [ami]
  }

  # The SSM agent starts at boot and needs the policy on the role.
  depends_on = [aws_iam_role_policy_attachment.ssm_core]
}
