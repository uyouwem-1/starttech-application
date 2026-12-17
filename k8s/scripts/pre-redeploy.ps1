[CmdletBinding()]
param(
    [string]$Region = "us-east-1",
    [string]$ExpectedAccountId = "858497607485",
    [string]$ProjectRoot = "C:\Users\PC\Documents\Cloud Engineering Proj\Enterprise CICD on Amazon EKS"
)

$ErrorActionPreference = "Stop"
$Failures = 0

function Check-Step([string]$Name, [scriptblock]$Test) {
    try {
        $result = & $Test
        Write-Host "[PASS] $Name" -ForegroundColor Green
        if ($result) { Write-Host "       $result" -ForegroundColor DarkGray }
    }
    catch {
        $script:Failures++
        Write-Host "[FAIL] $Name -> $($_.Exception.Message)" -ForegroundColor Red
    }
}

Write-Host "=== PRE-REDEPLOY CHECKS ($Region) ===" -ForegroundColor Cyan

Check-Step "Project root exists" {
    if (-not (Test-Path -LiteralPath $ProjectRoot)) { throw "Missing $ProjectRoot" }
    $ProjectRoot
}

foreach ($tool in @("aws", "terraform", "kubectl", "docker", "gh")) {
    Check-Step "CLI available: $tool" {
        $cmd = Get-Command $tool -ErrorAction Stop
        $cmd.Source
    }
}

Check-Step "AWS identity & account match" {
    $idJson = aws sts get-caller-identity --output json | ConvertFrom-Json
    if ($ExpectedAccountId -and $idJson.Account -ne $ExpectedAccountId) {
        throw "Account mismatch: got $($idJson.Account), expected $ExpectedAccountId"
    }
    "Account: $($idJson.Account) | ARN: $($idJson.Arn)"
}

Check-Step "Docker daemon reachable" {
    $null = docker info 2>&1
    if ($LASTEXITCODE -ne 0) { throw "Docker daemon is not running" }
    "Docker engine responsive"
}

Check-Step "GitHub CLI authenticated" {
    $null = gh auth status 2>&1
    if ($LASTEXITCODE -ne 0) { throw "gh not authenticated; run 'gh auth login'" }
    "GitHub CLI authenticated"
}

Check-Step "us-east-1 clean slate (no lingering VPCs/ALBs/NATs/EKS)" {
    $vpcs = aws ec2 describe-vpcs --region $Region --filters "Name=is-default,Values=false" --query "Vpcs[*].VpcId" --output text
    $albs = aws elbv2 describe-load-balancers --region $Region --query "LoadBalancers[*].LoadBalancerArn" --output text
    $nats = aws ec2 describe-nat-gateways --region $Region --filter "Name=state,Values=available,pending" --query "NatGateways[*].NatGatewayId" --output text
    $eks  = aws eks list-clusters --region $Region --query "clusters" --output text

    $issues = @()
    if ($vpcs) { $issues += "Non-default VPCs: $vpcs" }
    if ($albs) { $issues += "Load Balancers: $albs" }
    if ($nats) { $issues += "NAT Gateways: $nats" }
    if ($eks)  { $issues += "EKS Clusters: $eks" }
    if ($issues.Count -gt 0) { throw ($issues -join "; ") }
    "Clean slate confirmed"
}

Write-Host "`nPre-redeploy summary: $Failures failure(s)." -ForegroundColor $(if ($Failures -eq 0) { "Green" } else { "Yellow" })
if ($Failures -gt 0) { exit 1 }