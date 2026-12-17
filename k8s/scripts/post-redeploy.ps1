[CmdletBinding()]
param(
    [string]$Region = "us-east-1",
    [string]$ProjectRoot = "C:\Users\PC\Documents\Cloud Engineering Proj\Enterprise CICD on Amazon EKS",
    [string]$TerraformDir = "",
    [string]$Namespace = "default",
    [string]$HealthPath = "/health"
)

$ErrorActionPreference = "Stop"
$Failures = 0

function Check-Post([string]$Name, [scriptblock]$Action) {
    try {
        $msg = & $Action
        Write-Host "[PASS] $Name" -ForegroundColor Green
        if ($msg) { Write-Host "       $msg" -ForegroundColor DarkGray }
    }
    catch {
        $script:Failures++
        Write-Host "[FAIL] $Name -> $($_.Exception.Message)" -ForegroundColor Red
    }
}

if (-not $TerraformDir) {
    $mainTf = Get-ChildItem -Path $ProjectRoot -Filter "main.tf" -Recurse -ErrorAction SilentlyContinue |
        Where-Object { $_.FullName -notmatch "\\\.terraform\\" } |
        Select-Object -First 1
    if (-not $mainTf) { throw "Could not find main.tf under $ProjectRoot" }
    $TerraformDir = $mainTf.DirectoryName
}

Push-Location $TerraformDir
try {
    $tfOut = terraform output -json | ConvertFrom-Json
}
finally {
    Pop-Location
}

$ClusterName = if ($tfOut.PSObject.Properties.Name -contains "eks_cluster_name" -and $tfOut.eks_cluster_name.value) {
    [string]$tfOut.eks_cluster_name.value
} else {
    "starttech-cluster"
}
$AlbDns = if ($tfOut.PSObject.Properties.Name -contains "alb_dns_name" -and $tfOut.alb_dns_name.value) {
    [string]$tfOut.alb_dns_name.value
} else { "" }
$CfDomain = if ($tfOut.PSObject.Properties.Name -contains "cloudfront_domain_name" -and $tfOut.cloudfront_domain_name.value -and ($tfOut.cloudfront_domain_name.value -notmatch "^Pending")) {
    [string]$tfOut.cloudfront_domain_name.value
} else { "" }

Write-Host "=== POST-REDEPLOY HEALTH CHECKS ($Region) ===" -ForegroundColor Cyan

Check-Post "EKS cluster status is ACTIVE" {
    $status = aws eks describe-cluster --region $Region --name $ClusterName --query "cluster.status" --output text
    if ($status -ne "ACTIVE") { throw "Cluster status is '$status'" }
    "Cluster '$ClusterName' is ACTIVE"
}

Check-Post "All Kubernetes nodes are Ready" {
    $nodesJson = kubectl get nodes -o json | ConvertFrom-Json
    if (-not $nodesJson.items -or $nodesJson.items.Count -eq 0) { throw "No Kubernetes nodes found" }
    foreach ($node in $nodesJson.items) {
        $readyCond = $node.status.conditions | Where-Object { $_.type -eq "Ready" } | Select-Object -Last 1
        if ($readyCond.status -ne "True") { throw "Node $($node.metadata.name) Ready=$($readyCond.status)" }
    }
    "$($nodesJson.items.Count) node(s) Ready"
}

Check-Post "Pods in namespace '$Namespace' are Running/Ready" {
    $podsJson = kubectl get pods -n $Namespace -o json | ConvertFrom-Json
    if (-not $podsJson.items -or $podsJson.items.Count -eq 0) { throw "No pods found in namespace '$Namespace'" }
    foreach ($pod in $podsJson.items) {
        if ($pod.status.phase -ne "Running") {
            throw "Pod $($pod.metadata.name) is in phase '$($pod.status.phase)'"
        }
        foreach ($cs in $pod.status.containerStatuses) {
            if (-not $cs.ready) {
                throw "Container $($cs.name) in pod $($pod.metadata.name) is not Ready"
            }
        }
    }
    "$($podsJson.items.Count) pod(s) Running and Ready in '$Namespace'"
}

Check-Post "ALB active & target groups have healthy targets" {
    $lbs = aws elbv2 describe-load-balancers --region $Region --query "LoadBalancers[*].[LoadBalancerArn,LoadBalancerName,State.Code,DNSName]" --output json | ConvertFrom-Json
    if (-not $lbs -or $lbs.Count -eq 0) { throw "No load balancers found in $Region" }

    foreach ($lb in $lbs) {
        if ($lb[2] -ne "active") { throw "ALB $($lb[1]) state is $($lb[2])" }
        $tgs = aws elbv2 describe-target-groups --region $Region --load-balancer-arn $lb[0] --query "TargetGroups[*].TargetGroupArn" --output text
        foreach ($tgArn in ($tgs -split "\s+" | Where-Object { $_ })) {
            $healthStates = aws elbv2 describe-target-health --region $Region --target-group-arn $tgArn --query "TargetHealthDescriptions[*].TargetHealth.State" --output text
            $statesList = @($healthStates -split "\s+" | Where-Object { $_ })
            if ($statesList.Count -eq 0 -or ($statesList | Where-Object { $_ -ne "healthy" })) {
                throw "Target group $tgArn has non-healthy or empty targets: $($statesList -join ', ')"
            }
        }
    }
    "ALB active and targets healthy"
}

if ($AlbDns) {
    Check-Post "Backend HTTP health endpoint ($AlbDns$HealthPath)" {
        $uri = if ($AlbDns -match "^https?://") { "$AlbDns$HealthPath" } else { "http://$AlbDns$HealthPath" }
        $resp = Invoke-WebRequest -Uri $uri -UseBasicParsing -TimeoutSec 15
        if ($resp.StatusCode -lt 200 -or $resp.StatusCode -ge 400) {
            throw "Unexpected HTTP status $($resp.StatusCode)"
        }
        "HTTP $($resp.StatusCode) from $uri"
    }
}

if ($CfDomain) {
    Check-Post "CloudFront endpoint reachable ($CfDomain)" {
        $uri = if ($CfDomain -match "^https?://") { $CfDomain } else { "https://$CfDomain" }
        $resp = Invoke-WebRequest -Uri $uri -UseBasicParsing -TimeoutSec 15
        if ($resp.StatusCode -lt 200 -or $resp.StatusCode -ge 400) {
            throw "Unexpected HTTP status $($resp.StatusCode)"
        }
        "HTTP $($resp.StatusCode) from $uri"
    }
}

Write-Host "`nPost-redeploy summary: $Failures failure(s)." -ForegroundColor $(if ($Failures -eq 0) { "Green" } else { "Yellow" })
if ($Failures -gt 0) { exit 1 }