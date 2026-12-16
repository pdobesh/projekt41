# Access to the k3s node

The node has no inbound rule, no SSH key and no open port. The only way in is AWS Systems Manager (SSM) Session Manager: the SSM agent on the node keeps an outbound connection to AWS, and the AWS CLI on your machine reaches the node through AWS. The Kubernetes API (port 6443) is reached through an SSM port forwarding session.

A running node costs about 0.11 USD an hour (PLAN.md, section 7). Stop it the same day. If you forget, the nightly reaper (`reaper.yml`, 23:00 UTC) switches it off; do not rely on it, because a scheduled run can start late or be replaced by a newer run in the queue.

## What you need

- AWS CLI v2 and the Session Manager plugin.
- kubectl, at most one minor version away from k3s (`k3s_version` in `infra/envs/lab/lab.tfvars`, now v1.37).
- An AWS profile that may start Session Manager sessions in eu-north-1; in this lab that is the owner's `tf-admin`. A read-only profile (`ReadOnlyAccess`) can run step 1 and the final check of step 5, but cannot start a session.
- `gh`, or the Actions tab on GitHub, to run the workflow `session.yml`.

The commands are for bash (Linux, macOS or WSL). Set the profile and the Region once per terminal:

```bash
export AWS_PROFILE=tf-admin
export AWS_REGION=eu-north-1
```

On Ubuntu, for example in WSL, install the two tools if they are missing:

```bash
# Session Manager plugin, as in the AWS guide "Install the Session Manager plugin on Debian Server
# and Ubuntu Server". AWS also documents how to verify the package's signature.
curl -fsSLo /tmp/session-manager-plugin.deb \
  https://s3.amazonaws.com/session-manager-downloads/plugin/latest/ubuntu_64bit/session-manager-plugin.deb
sudo dpkg -i /tmp/session-manager-plugin.deb
session-manager-plugin   # "The Session Manager plugin is installed successfully. ..."

# kubectl, pinned to the Kubernetes version of k3s and checked against its published SHA-256.
v=v1.37.3
curl -fsSLo /tmp/kubectl "https://dl.k8s.io/release/${v}/bin/linux/amd64/kubectl"
echo "$(curl -fsSL "https://dl.k8s.io/release/${v}/bin/linux/amd64/kubectl.sha256")  /tmp/kubectl" | sha256sum --check
mkdir -p ~/.local/bin && install -m 0755 /tmp/kubectl ~/.local/bin/kubectl
kubectl version --client
```

## Start the node

```bash
gh workflow run session.yml --repo pdobesh/projekt41 --ref main -f action=start
```

Or on GitHub: **Actions**, **session**, **Run workflow**, action `start`. The run is named `session: start` and waits for approval: open it, choose **Review deployments**, tick `prod` and approve. The job summary shows the instance ID when the apply is done.

Every start creates a fresh instance: a new instance ID, a fresh k3s install, a new cluster CA.

## 1. Check that SSM lists the node

```bash
NODE_ID=$(aws ec2 describe-instances \
  --filters Name=tag:Project,Values=lab Name=instance-state-name,Values=running \
  --query 'Reservations[].Instances[].InstanceId' --output text)
echo "${NODE_ID}"

aws ssm describe-instance-information \
  --filters "Key=InstanceIds,Values=${NODE_ID}" \
  --query 'InstanceInformationList[].[InstanceId,PingStatus,PlatformName]' --output text
```

Expected: the instance ID, `Online` and `Ubuntu`. In the first session SSM listed the node within 18 seconds of the launch, and k3s was `Ready` 27 seconds after the launch. While the list is empty, wait and ask again. Filter by the tag `Project = lab`: the account may run instances of other projects.

## 2. Fetch the kubeconfig, once per session

k3s writes the cluster's admin kubeconfig to `/etc/rancher/k3s/k3s.yaml`, readable by root only. It is fetched through an SSM session with `sudo` and saved as `~/.kube/lab-k3s.yaml`. Never save it inside the repository; `.gitignore` covers `kubeconfig*`, `*k3s.yaml` and `*.kubeconfig` only as a last line of defence.

First wait until cloud-init has finished the k3s install from `user_data`:

```bash
aws ssm start-session --target "${NODE_ID}" \
  --document-name AWS-StartNonInteractiveCommand \
  --parameters '{"command":["cloud-init status --wait"]}'
```

Expected: `status: done`. `status: error` means the install failed: see *Troubleshooting*.

Then fetch the file:

```bash
mkdir -p ~/.kube
( umask 077
  aws ssm start-session --target "${NODE_ID}" \
    --document-name AWS-StartNonInteractiveCommand \
    --parameters '{"command":["sudo base64 /etc/rancher/k3s/k3s.yaml"]}' \
  | tr -d '\r' | grep -E '^[A-Za-z0-9+/=]+$' | base64 -d > ~/.kube/lab-k3s.yaml )
kubectl --kubeconfig ~/.kube/lab-k3s.yaml config view --minify -o jsonpath='{.clusters[0].cluster.server}{"\n"}'
```

Expected: `https://127.0.0.1:6443`. The session's own messages (`Starting session with SessionId: ...`) share the output with the file; the file travels as base64, so the filter keeps exactly its lines and `base64 -d` restores it byte for byte. It never passes through the clipboard, the shell history or a log. The file is readable by you only (`umask 077`), and `config view` prints no keys.

## 3. Forward the API port

```bash
aws ssm start-session --target "${NODE_ID}" \
  --document-name AWS-StartPortForwardingSession \
  --parameters '{"portNumber":["6443"],"localPortNumber":["6443"]}'
```

It prints `Waiting for connections...` and keeps running: leave it open and use a second terminal for step 4. k3s issues its API certificate for `127.0.0.1` and `localhost`, so the kubeconfig works unchanged. If local port 6443 is taken, choose another local port and point the kubeconfig at it: `kubectl --kubeconfig ~/.kube/lab-k3s.yaml config set-cluster default --server=https://127.0.0.1:<port>`.

## 4. Check the node

```bash
export KUBECONFIG=~/.kube/lab-k3s.yaml
kubectl get nodes -o wide
```

Expected: one node with the status `Ready`. Right after the install it can be `NotReady` for a short while; ask again.

Pods cannot reach the instance metadata service: IMDSv2 with hop limit 1 answers only the host itself (PLAN.md, section 10, issue 10). Nothing in this lab needs it.

## 5. Stop the node

```bash
gh workflow run session.yml --repo pdobesh/projekt41 --ref main -f action=stop
```

Approve it in `prod` as for the start; the job summary then says `No node`. End the port forwarding with Ctrl+C and delete the kubeconfig. Its credentials stop working with the node, and the next session has a new cluster CA, so step 2 repeats every session.

```bash
rm -f ~/.kube/lab-k3s.yaml

# Nothing of the lab may be left. Expected: no output.
aws ec2 describe-instances \
  --filters Name=tag:Project,Values=lab Name=instance-state-name,Values=pending,running,stopping,stopped \
  --query 'Reservations[].Instances[].InstanceId' --output text
```

## What else ends a session

- A merge to `main` that touches `infra/` runs `terraform.yml`. Its apply, once approved, sets `node_enabled = false` and terminates the node; a pull request plan made while the node runs shows `1 to destroy` (PLAN.md, section 10, issue 7). Merge such changes between sessions.
- The nightly reaper, `reaper.yml`, at 23:00 UTC (midnight or 1 am in Prague), without an approval. Do not start a session shortly before that time.

All of them share the concurrency group `terraform-lab` with `session.yml`, and so does the weekly `drift.yml`: one run at a time. GitHub keeps only the newest waiting run of a group, so a run that waits behind another one can be cancelled by a newer one; start it again. Pull request runs of `terraform.yml` are not in the group: they never wait for these runs and never replace one.

## Troubleshooting

| Symptom | Cause and fix |
|---|---|
| `SessionManagerPlugin is not found` | Install the Session Manager plugin (above). |
| Step 1 lists nothing after five minutes | The agent cannot reach SSM. Check that the instance is running and has the instance profile `lab-node`. |
| `AccessDeniedException` on `start-session` | The profile may not start sessions. Use a profile with `ssm:StartSession`. |
| `status: error` in step 2 | The k3s install in `user_data` failed. Read its log: run the first command of step 2 with `sudo tail -n 50 /var/log/cloud-init-output.log` as the command. |
| `No such file or directory` in step 2 | k3s is not installed yet: wait for `status: done`. |
| kubectl: `connection refused` or `Unable to connect to the server` | The port forwarding of step 3 is not running. |
| kubectl: `x509: certificate signed by unknown authority` | The kubeconfig is from an earlier session: repeat step 2. |
| A run shows `Cancelled` and none of its jobs ran | A newer run of `terraform-lab` replaced it while it waited (PLAN.md, section 10, issue 18). A run that waits for its approval in `prod` also holds the group. Approve or cancel that run, then start the cancelled one again. |

For a look around on the node, `aws ssm start-session --target "${NODE_ID}"` opens a shell as `ssm-user`, who may use `sudo`.
