#!/usr/bin/env bash
# Run inside the dedicated guest after packages, certificates and config are installed.
set -Eeuo pipefail
stage=configuration
trap 'printf "SceneSim guest setup failed at %s (exit %s)\n" "$stage" "$?" >&2' ERR
prosodyctl check config
stage=enable
systemctl enable prosody.service
stage=start
systemctl restart prosody.service
stage=active
systemctl is-active --quiet prosody.service
printf 'SceneSim Prosody configuration and service activation passed\n'
