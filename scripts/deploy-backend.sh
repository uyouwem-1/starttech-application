#!/usr/bin/env bash
set -euo pipefail

AWS_REGION="${AWS_REGION:-us-east-1}"
AWS_ACCOUNT_ID=$(aws sts get-caller-identity --query Account --output text)
ECR_REPO="${AWS_ACCOUNT_ID}.dkr.ecr.${AWS_REGION}.amazonaws.com/starttech-backend-api"
TAG="${1:-$(git rev-parse --short HEAD)}"

cd "$(dirname "$0")/.."
aws ecr get-login-password --region "$AWS_REGION" | docker login --username AWS --password-stdin "${AWS_ACCOUNT_ID}.dkr.ecr.${AWS_REGION}.amazonaws.com"
docker build -t "${ECR_REPO}:${TAG}" ./backend
docker push "${ECR_REPO}:${TAG}"

sed -i "s|image: .*starttech-backend-api:.*|image: ${ECR_REPO}:${TAG}|g" k8s/deployment.yaml
aws eks update-kubeconfig --region "$AWS_REGION" --name starttech-cluster
kubectl apply -f k8s/
kubectl rollout status deployment/backend-api --timeout=180s