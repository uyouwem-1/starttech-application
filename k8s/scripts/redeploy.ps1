[CmdletBinding()]
param(
    [string]$Region = "us-east-1",
    [string]$ProjectRoot = "C:\Users\PC\Documents\Cloud Engineering Proj\Enterprise CICD on Amazon EKS",
    [string]$TerraformDir = "",
    [string]$BackendDir = "",
    [string]$K8sDir = "",
    [string]$FrontendDir = "",
    [string]$Namespace = "default",
    [string]$BackendDeploymentName = "",
    [string]$BackendContainerName = "",
    [string]$GitHubRepo = "",
    [switch]$SkipFrontendBuild,
    [switch]$SyncGitHubSecrets
)

$ErrorActionPreference = "Stop"

function Resolve-Or-Find([string]$ExplicitPath, [string]$FallbackPattern, [string]$Label) {
    if ($ExplicitPath -and (Test-Path -LiteralPath $ExplicitPath)) {
        return (Resolve-Path -LiteralPath $ExplicitPath).Path
    }
    $found = Get-ChildItem -Path $ProjectRoot -Recurse -ErrorAction SilentlyContinue |
        Where-Object { $_.FullName -match $FallbackPattern } |
        Select-Object -First 1
    if ($found) {
        return $found.FullName
    }
    throw "Could not locate $Label under $ProjectRoot. Pass -$Label explicitly."
}

Write-Host "=== 1. Resolving Project Paths ===" -ForegroundColor Cyan
if (-not $TerraformDir) {
    $mainTf = Get-ChildItem -Path $ProjectRoot -Filter "main.tf" -Recurse -ErrorAction SilentlyContinue |
        Where-Object { $_.FullName -notmatch "\\\.terraform\\" } |
        Select-Object -First 1
    if (-not $mainTf) { throw "Could not find main.tf under $ProjectRoot" }
    $TerraformDir = $mainTf.DirectoryName
}
Write-Host "Terraform Dir : $TerraformDir"

if (-not $BackendDir) {
    $df = Get-ChildItem -Path $ProjectRoot -Filter "Dockerfile" -Recurse -ErrorAction SilentlyContinue |
        Where-Object { $_.FullName -notmatch "frontend|client|ui|node_modules" } |
        Select-Object -First 1
    if (-not $df) { throw "Could not find backend Dockerfile under $ProjectRoot" }
    $BackendDir = $df.DirectoryName
}
Write-Host "Backend Dir   : $BackendDir"

if (-not $K8sDir) {
    $k8sFile = Get-ChildItem -Path $ProjectRoot -Include "*.yaml","*.yml" -Recurse -ErrorAction SilentlyContinue |
        Where-Object { $_.FullName -match "k8s|kubernetes|manifests|deploy" -and $_.FullName -notmatch "node_modules|\.terraform" } |
        Select-Object -First 1
    if ($k8sFile) { $K8sDir = $k8sFile.DirectoryName }
}
Write-Host "K8s Dir       : $(if ($K8sDir) { $K8sDir } else { 'None found (skipping kubectl apply)' })"

if (-not $FrontendDir) {
    $pkg = Get-ChildItem -Path $ProjectRoot -Filter "package.json" -Recurse -ErrorAction SilentlyContinue |
        Where-Object { $_.FullName -notmatch "node_modules" } |
        Select-Object -First 1
    if ($pkg) { $FrontendDir = $pkg.DirectoryName }
}
Write-Host "Frontend Dir  : $(if ($FrontendDir) { $FrontendDir } else { 'None found (skipping frontend)' })"

Write-Host "`n=== 2. Provisioning Infrastructure with Terraform ===" -ForegroundColor Cyan
Push-Location $TerraformDir
try {
    terraform init -upgrade=false
    terraform validate
    terraform apply -auto-approve

    $tfOutputsRaw = terraform output -json | ConvertFrom-Json
}
finally {
    Pop-Location
}

function Get-TfOut([string]$Key) {
    if ($tfOutputsRaw.PSObject.Properties.Name -contains $Key) {
        $val = $tfOutputsRaw.$Key.value
        if ($val -and ($val -notmatch "^Pending")) { return [string]$val }
    }
    return ""
}

$ClusterName       = Get-TfOut "eks_cluster_name"
if (-not $ClusterName) { $ClusterName = "starttech-cluster" }
$EcrRepoUrl        = Get-TfOut "ecr_repository_url"
$S3BucketName      = Get-TfOut "s3_bucket_name"
$CloudFrontDistId  = Get-TfOut "cloudfront_distribution_id"
$AlbDnsName        = Get-TfOut "alb_dns_name"
$RedisEndpoint     = Get-TfOut "redis_endpoint"

Write-Host "EKS Cluster   : $ClusterName"
Write-Host "ECR Repo URL  : $EcrRepoUrl"
Write-Host "S3 Bucket     : $S3BucketName"
Write-Host "CloudFront ID : $CloudFrontDistId"
Write-Host "ALB DNS       : $AlbDnsName"

Write-Host "`n=== 3. Configuring kubectl & Waiting for EKS Nodes ===" -ForegroundColor Cyan
aws eks update-kubeconfig --region $Region --name $ClusterName
kubectl wait --for=condition=Ready nodes --all --timeout=300s

Write-Host "`n=== 4. Building & Pushing Backend Image to ECR ===" -ForegroundColor Cyan
if (-not $EcrRepoUrl) {
    throw "Terraform output 'ecr_repository_url' is empty; check your Terraform outputs."
}
$RegistryHost = ($EcrRepoUrl -split "/")[0]
aws ecr get-login-password --region $Region | docker login --username AWS --password-stdin $RegistryHost

$ImageTag = "latest"
Push-Location $BackendDir
try {
    docker build -t "${EcrRepoUrl}:${ImageTag}" .
    docker push "${EcrRepoUrl}:${ImageTag}"
}
finally {
    Pop-Location
}

Write-Host "`n=== 5. Deploying Kubernetes Manifests & Rolling Out Backend ===" -ForegroundColor Cyan
if ($K8sDir -and (Test-Path -LiteralPath $K8sDir)) {
    kubectl apply -R -f $K8sDir
}

$DeploymentsJson = kubectl get deployments -n $Namespace -o json | ConvertFrom-Json
$TargetDeploy = if ($BackendDeploymentName) {
    $DeploymentsJson.items | Where-Object { $_.metadata.name -eq $BackendDeploymentName } | Select-Object -First 1
} else {
    $DeploymentsJson.items | Select-Object -First 1
}

if ($TargetDeploy) {
    $deployName = $TargetDeploy.metadata.name
    $containers = @($TargetDeploy.spec.template.spec.containers)
    $containerName = if ($BackendContainerName) { $BackendContainerName } else { $containers[0].name }

    kubectl set image "deployment/$deployName" "$containerName=${EcrRepoUrl}:${ImageTag}" -n $Namespace
    kubectl rollout status "deployment/$deployName" -n $Namespace --timeout=300s
} else {
    Write-Warning "No Kubernetes deployment found in namespace '$Namespace' to roll out."
}

Write-Host "`n=== 6. Building & Syncing Frontend to S3 / CloudFront ===" -ForegroundColor Cyan
if ($FrontendDir -and $S3BucketName) {
    Push-Location $FrontendDir
    try {
        if (-not $SkipFrontendBuild -and (Test-Path -LiteralPath "package.json")) {
            npm ci
            npm run build
        }
        $DistFolder = if (Test-Path -LiteralPath "dist") { "dist" } elseif (Test-Path -LiteralPath "build") { "build" } else { "" }
        if ($DistFolder) {
            aws s3 sync $DistFolder "s3://$S3BucketName" --region $Region --delete
        } else {
            Write-Warning "No 'dist' or 'build' folder found in $FrontendDir; skipping S3 sync."
        }
    }
    finally {
        Pop-Location
    }

    if ($CloudFrontDistId) {
        aws cloudfront create-invalidation --distribution-id $CloudFrontDistId --paths "/*" | Out-Null
        Write-Host "Triggered CloudFront invalidation for $CloudFrontDistId"
    }
}

Write-Host "`n=== 7. Optional GitHub Secrets Sync ===" -ForegroundColor Cyan
if ($SyncGitHubSecrets) {
    if (-not $GitHubRepo) {
        $remoteUrl = git -C $ProjectRoot remote get-url origin 2>$null
        if ($remoteUrl -match "github\.com[:/](.+?/.+?)(\.git)?$") {
            $GitHubRepo = $Matches[1]
        }
    }
    if ($GitHubRepo) {
        $secretMap = @{
            "REDIS_ENDPOINT"           = $RedisEndpoint
            "S3_BUCKET_NAME"           = $S3BucketName
            "CLOUDFRONT_DISTRIBUTION_ID" = $CloudFrontDistId
            "ALB_DNS_NAME"             = $AlbDnsName
        }
        foreach ($kv in $secretMap.GetEnumerator()) {
            if ($kv.Value) {
                gh secret set $kv.Key --repo $GitHubRepo --body $kv.Value
                Write-Host "Synced secret $($kv.Key) to $GitHubRepo"
            }
        }
    } else {
        Write-Warning "Could not determine GitHub repository; pass -GitHubRepo owner/repo to sync secrets."
    }
}

Write-Host "`nRedeploy script completed!" -ForegroundColor Green