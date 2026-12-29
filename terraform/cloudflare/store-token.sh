#!/bin/sh
# Copy the tunnel's run token from this root's state into the 1Password item "media-stack"
# (field cloudflared_tunnel_token), which stack/cloudflared/secrets.env.tpl references.
# The token travels only through environment variables and stdin, never argv or the terminal.
# usage (after ./tf.sh apply): ./store-token.sh
set -eu
cd "$(dirname "$0")"
vault=xmjfgnsondcvlqa6bovelwdztm
item=media-stack
field=cloudflared_tunnel_token

CF_TUNNEL_TOKEN=$(./tf.sh output -raw tunnel_token)
[ -n "$CF_TUNNEL_TOKEN" ] || { echo "store-token.sh: empty tunnel_token output" >&2; exit 1; }
export CF_TUNNEL_TOKEN

op item get "$item" --vault "$vault" --format json \
  | jq --arg f "$field" '
      .fields = ([.fields[] | select(.label != $f)]
                 + [{id: $f, label: $f, type: "CONCEALED", value: env.CF_TUNNEL_TOKEN}])' \
  | op item edit "$item" --vault "$vault" >/dev/null

if [ "$(op read "op://$vault/$item/$field")" = "$CF_TUNNEL_TOKEN" ]; then
  echo "store-token.sh: $item/$field updated and verified"
else
  echo "store-token.sh: $item/$field does NOT match the state" >&2
  exit 1
fi
