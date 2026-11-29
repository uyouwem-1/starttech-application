#!/usr/bin/env bash
set -euo pipefail

: "${S3_BUCKET_NAME:?Set S3_BUCKET_NAME environment variable}"
: "${CLOUDFRONT_DISTRIBUTION_ID:?Set CLOUDFRONT_DISTRIBUTION_ID environment variable}"

cd "$(dirname "$0")/../frontend"
npm ci
npm run build
aws s3 sync dist/ "s3://${S3_BUCKET_NAME}" --delete
aws cloudfront create-invalidation --distribution-id "${CLOUDFRONT_DISTRIBUTION_ID}" --paths "/*"