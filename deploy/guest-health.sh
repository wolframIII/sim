#!/usr/bin/env bash
# Validate the actual XMPP STARTTLS listener and its certificate chain.
set -Eeuo pipefail
trap 'printf "SceneSim guest health check failed (exit %s)\n" "$?" >&2' ERR
systemctl is-active --quiet prosody.service
timeout 15s openssl s_client -starttls xmpp -connect 127.0.0.1:5222 \
  -xmpphost sim.prd.inet -servername sim.prd.inet -verify_hostname sim.prd.inet \
  -verify_return_error -CAfile /etc/prosody/ca/scenesim-ca.crt </dev/null >/dev/null 2>&1
printf 'SceneSim XMPP TLS listener verified\n'
