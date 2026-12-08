#!/usr/bin/env bash
# Deploy one immutable image tag (a git SHA) and wait for the rollout.
#
#   infra/k8s/deploy.sh <git-sha> ["reason shown in rollout history"]
#
# The tag is chosen at deploy time instead of being committed in deployment.yaml, so
# re-applying the manifests can never silently roll pods back to an old image.
# Roll back with: kubectl -n llmops rollout undo deployment/support-assistant
set -euo pipefail

tag=${1:?usage: deploy.sh <git-sha> [reason]}
reason=${2:-"deploy $tag"}
reason=${reason//\"/}  # embedded in YAML below
here=$(cd "$(dirname "$0")" && pwd)
# Registry host: $REGISTRY, else read from Terraform (needs the stack up and its local state).
# Validate the Terraform value: with no outputs, terraform prints a warning to stdout and exits 0.
if [ -z "${REGISTRY:-}" ]; then
  url=$(terraform -chdir="$here/../terraform" output -raw ecr_repository_url 2>/dev/null || true)
  case $url in
    *.dkr.ecr.*.amazonaws.com/*) REGISTRY=${url%%/*} ;;
    *) echo "deploy.sh: set REGISTRY=<account-id>.dkr.ecr.us-east-1.amazonaws.com, or run terraform apply first" >&2
       exit 1 ;;
  esac
fi
registry=$REGISTRY

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
cp "$here"/*.yaml "$work"/

cat >> "$work/kustomization.yaml" <<YAML

images:
  - name: support-assistant
    newName: $registry/llmops-support-assistant
    newTag: "$tag"

patches:
  - target: {kind: Deployment, name: support-assistant}
    patch: |-
      - op: add
        path: /metadata/annotations
        value: {kubernetes.io/change-cause: "$reason"}
YAML

kubectl apply -k "$work"
kubectl -n llmops rollout status deployment/support-assistant --timeout=300s
kubectl -n llmops rollout history deployment/support-assistant | tail -3
