 STARTTECH- APPLICATION

Application source code, Kubernetes manifests, operational shell scripts, and GitHub Actions CI/CD pipelines for the StartTech Golang backend API and React frontend.

## Live Application & Verification Endpoints

- **Frontend Application (CloudFront):** https://d3ks0x30pdrcr5.cloudfront.net
- **Backend API Health Check:** https://d3ks0x30pdrcr5.cloudfront.net/api/v1/health
- **Direct ALB Health Endpoint:** http://k8s-default-backenda-b08313ca8a-1218673443.us-east-1.elb.amazonaws.com/api/v1/health

 Architecture & Components

- `frontend/`: React single-page application (`package.json`, `src/`) built and synced to Amazon S3 and invalidated on Amazon CloudFront.
- `backend/`: Golang REST API (`main.go`, `Dockerfile`) built into a Docker image, pushed to Amazon ECR, and deployed onto Amazon EKS (`starttech-cluster`).
- `k8s/`: Kubernetes manifests (`deployment.yaml`, `service.yaml`, `ingress.yaml`) defining backend pods, cluster networking, and Application Load Balancer (ALB) ingress routing.
- `scripts/`: Operational scripts for manual deployments (`deploy-frontend.sh`, `deploy-backend.sh`), endpoint verification (`health-check.sh`), and deployment recovery (`rollback.sh`).
- `.github/workflows/`: Automated CI/CD workflows (`frontend-ci-cd.yml` and `backend-ci-cd.yml`).

 Repository Layout

starttech-application/
Γö£ΓöÇΓöÇ .github/
Γöé   ΓööΓöÇΓöÇ workflows/
Γöé       Γö£ΓöÇΓöÇ frontend-ci-cd.yml
Γöé       ΓööΓöÇΓöÇ backend-ci-cd.yml
Γö£ΓöÇΓöÇ frontend/
Γöé   Γö£ΓöÇΓöÇ package.json
Γöé   ΓööΓöÇΓöÇ src/
Γö£ΓöÇΓöÇ backend/
Γöé   Γö£ΓöÇΓöÇ main.go
Γöé   ΓööΓöÇΓöÇ Dockerfile
Γö£ΓöÇΓöÇ k8s/
Γöé   Γö£ΓöÇΓöÇ deployment.yaml
Γöé   Γö£ΓöÇΓöÇ service.yaml
Γöé   ΓööΓöÇΓöÇ ingress.yaml
ΓööΓöÇΓöÇ scripts/
    Γö£ΓöÇΓöÇ deploy-frontend.sh
    Γö£ΓöÇΓöÇ deploy-backend.sh
    Γö£ΓöÇΓöÇ health-check.sh
    ΓööΓöÇΓöÇ rollback.sh

    Note: Lifecycle Scripts Location: 
    Teardown.ps1 and Redeploy.ps1 reside in the parent workspace directory (Enterprise CICD on Amazon EKS\) alongside the starttech-application.

    GitHub Actions Secrets & Variables:
    I configured my secrets and variables entries on uyouwem-1/starttech-application under Settings -> Secrets and variables -> Actions.
    Repository Secrets (secrets.*):
    1) Name: AWS_ACCESS_KEY_ID
    Used By: backend-ci-cd.yml, frontend-ci-cd.yml
    Example / Format: AKIA...
    Purpose: IAM access key ID used by GitHub Actions to authenticate with AWS (ECR, EKS, S3, CloudFront).
    2) Name: AWS_SECRET_ACCESS_KEY
    Used: backend-ci-cd.yml, frontend-ci-cd.yml
    By	Example / Format: <secret-key>
    Purpose: IAM secret access key paired with AWS_ACCESS_KEY_ID.
    3) Name: MONGO_URI
    Used By: Backend runtime / deployment config
    Example / Format: mongodb+srv://<user>:<pass>@<cluster>.mongodb.net/...
    Purpose: MongoDB connection string injected into the backend environment/secrets.

    Repository Variables (vars.*)
    1) Name: S3_BUCKET_NAME
    Used By: frontend-ci-cd.yml (aws s3 sync dist/ s3://...)
    Synced by redeploy.ps1?: Yes (gh variable set)
    Example / Format: starttech-frontend-<id>
    Purpose: Target S3 bucket hosting compiled React static assets.
    2) Name: CLOUDFRONT_DISTRIBUTION_ID
    Used By: frontend-ci-cd.yml (aws cloudfront create-invalidation)
    Synced by redeploy.ps1?: Yes (gh variable set)
    Example / Format: E1234567890ABC
    Purpose: CloudFront distribution ID invalidated after frontend uploads so users receive fresh assets.
    3) Name: REDIS_ENDPOINT
    Used By: Backend deployment / runtime config
    Synced by redeploy.ps1?: Yes (gh variable set)
    Example / Format: starttech-redis.xxxxxx.0001.use1.cache.amazonaws.com
    Purpose: ElastiCache Redis primary endpoint used by the Go backend for caching.
    4) Name: AWS_REGION
    Used By: CI/CD & deployment scripts
    Synced by redeploy.ps1?: Optional / static
    Example / Format: us-east-1
    Purpose: AWS region where EKS, ECR, S3, and ElastiCache resources are deployed.
    5) Name: ECR_REPOSITORY
    Used By: backend-ci-cd.yml / deploy-backend.sh
    Synced by redeploy.ps1?: Optional / static
    Example / Format: starttech-backend
    Purpose: Amazon ECR repository name storing versioned Go backend Docker images.
    6) Name: EKS_CLUSTER_NAME
    Used By: backend-ci-cd.yml / deploy-backend.sh
    Synced by redeploy.ps1?: Optional / static
    Example / Format: starttech-cluster
    Purpose: Target Amazon EKS cluster name for kubectl deployments.

    Operational Scripts (scripts/):
    I built and pushed the Go backend image to ECR and applies k8s/ manifests to EKS using ./scripts/deploy-backend.sh
    I built the React app (npm run build), syncs dist/ to S3_BUCKET_NAME, and creates a CloudFront cache invalidation using ./scripts/deploy-frontend.sh
    To Verify the /api/v1/health and live frontend availability, I used ./scripts/health-check.sh
    To Roll back the Kubernetes backend deployment to the previous stable revision incase an issue occurs, I used ./scripts/rollback.sh

    Infrastructure Lifecycle Integration (teardown.ps1 & redeploy.ps1):
    To save cost, i had to destroy my AWS resources when not in used and then recreate them when needed. Infrastructure endpoints (S3_BUCKET_NAME, CLOUDFRONT_DISTRIBUTION_ID, REDIS_ENDPOINT, and ALB_DNS_NAME) is known to rotate whenever AWS resources are destroyed and recreated.
    1) Cost Shutdown (teardown.ps1): 
    Outside active development or grading windows, I 'tear down' billable AWS resources from the parent workspace folder.
    2) Verify GitHub CLI (gh) Auth: 
    I also carried out a pre-redeployment checks to confirm gh is authenticated as uyouwem-1 (repo and workflow scopes) so that my redeploy.ps1 can sync updated variables automatically.
    3) Redeploy & Sync Variables (redeploy.ps1): 
    To work on my AWS resources, I recreate my infrastructure and let 'redeploy.ps1' update S3_BUCKET_NAME, CLOUDFRONT_DISTRIBUTION_ID, REDIS_ENDPOINT, and ALB_DNS_NAME via gh variable set.
    4) Deploy Application:
    I Triggered backend-ci-cd.yml and frontend-ci-cd.yml (or run ./scripts/deploy-backend.sh and ./scripts/deploy-frontend.sh) so EKS pods and S3/CloudFront reflect the latest code and synced endpoints.
    5) Health Verification:
    I also verify pod readiness, backend health (/api/v1/health), and CloudFront delivery.
