# 1Password references only. playbooks/media-stack.yml resolves this with `op inject` into
# /opt/media-stack/stack/oauth2-proxy/secrets.env (mode 600) on the VM; never commit the result.
OAUTH2_PROXY_OIDC_ISSUER_URL=op://xmjfgnsondcvlqa6bovelwdztm/media-stack/oauth2_proxy_issuer_url
OAUTH2_PROXY_CLIENT_ID=op://xmjfgnsondcvlqa6bovelwdztm/media-stack/oauth2_proxy_client_id
OAUTH2_PROXY_CLIENT_SECRET=op://xmjfgnsondcvlqa6bovelwdztm/media-stack/oauth2_proxy_client_secret
OAUTH2_PROXY_COOKIE_SECRET=op://xmjfgnsondcvlqa6bovelwdztm/media-stack/oauth2_proxy_cookie_secret
ALLOWED_EMAILS=op://xmjfgnsondcvlqa6bovelwdztm/media-stack/oauth2_proxy_allowed_emails
