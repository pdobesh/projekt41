# Every apply from main and every reaper run leaves the node off. Only session.yml start
# passes -var="node_enabled=true".
node_enabled = false

# Stable channel on 2026-12-15 (https://update.k3s.io/v1-release/channels). A new value
# replaces a running node.
k3s_version = "v1.37.3+k3s1"
