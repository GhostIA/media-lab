#!/bin/sh
# Run terraform in this directory with the Cloudflare credentials from the 1Password Environment that
# is mounted as .env at the repo root (a named pipe: values never land on disk). Keys in it:
#   api_token account_id zone_id (used here), team_domain allowed_emails (not used yet)
# usage: ./tf.sh init | plan | apply | output ...
# The .env of the main checkout is used from git worktrees too; override with CLOUDFLARE_ENV_FILE.
set -eu
cd "$(dirname "$0")"
env_file=${CLOUDFLARE_ENV_FILE:-$(git rev-parse --path-format=absolute --git-common-dir)/../.env}
if [ ! -r "$env_file" ]; then
  echo "tf.sh: $env_file not readable (is the 1Password Environment mounted?)" >&2
  exit 1
fi
# Read the pipe exactly once, taking only the keys needed here. Parsed, never sourced or eval'd
# (`.` does not reliably read a named pipe, and the file's text should not run as shell code).
CLOUDFLARE_API_TOKEN='' TF_VAR_account_id='' TF_VAR_zone_id=''
while IFS= read -r line || [ -n "$line" ]; do
  key=${line%%=*} val=${line#*=}
  val=${val#\"} val=${val%\"}
  case $key in
    api_token)  CLOUDFLARE_API_TOKEN=$val ;;
    account_id) TF_VAR_account_id=$val ;;
    zone_id)    TF_VAR_zone_id=$val ;;
  esac
done < "$env_file"
unset line key val
for v in CLOUDFLARE_API_TOKEN TF_VAR_account_id TF_VAR_zone_id; do
  eval "[ -n \"\$$v\" ]" || { echo "tf.sh: $v not found in $env_file" >&2; exit 1; }
done
export CLOUDFLARE_API_TOKEN TF_VAR_account_id TF_VAR_zone_id
# Keycloak client secret for the Access login provider (1Password, same value as in Keycloak)
TF_VAR_keycloak_access_client_secret=$(op read "op://xmjfgnsondcvlqa6bovelwdztm/media-stack/keycloak_client_secret_cloudflare")
export TF_VAR_keycloak_access_client_secret
exec terraform "$@"
