#!/usr/bin/env bash
set -euo pipefail

ENDPOINT="${1:?Usage: ./health-check.sh <cloudfront-or-alb-url>}"
echo "==> Checking ${ENDPOINT}/api/v1/health..."
curl -fsSL "${ENDPOINT}/api/v1/health" | jq . || curl -fsSL "${ENDPOINT}/api/v1/health"