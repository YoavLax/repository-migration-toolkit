<#
.SYNOPSIS
    Lists repositories where the default branch is not "master"
.DESCRIPTION
    This script reads repository names from a CSV file and checks each repository's default branch.
    It creates a report of repositories that use a default branch other than "master" (such as "main",
    "develop", etc.). Useful for auditing branch naming conventions across an organization.
    Requires GitHub CLI (gh) to be installed and authenticated.
.PARAMETER CsvFilePath
    Path to CSV file containing repository names to check
.PARAMETER GitHubOrganization
    The GitHub organization where the repositories are located
.PARAMETER GitHubToken
    Personal Access Token for GitHub with read access to repositories
.EXAMPLE
    .\List-NonMasterDefaultBranch.ps1 -CsvFilePath "allrepos.csv" -GitHubOrganization "myorg" -GitHubToken "ghp_xxx"
#>

param(
    [Parameter(Mandatory=$true)]
    [string]$CsvFilePath,
    
    [Parameter(Mandatory=$true)]
    [string]$GitHubOrganization,
    
    [Parameter(Mandatory=$true)]
    [string]$GitHubToken
)

# Function to check repository default branch
function Get-RepositoryDefaultBranch {
    param(
        [string]$Organization,
        [string]$Repository,
        [string]$Token
    )
    
    try {
        # Set the GitHub token for authentication
        $env:GH_TOKEN = $Token
        
        # Get repository information including default branch
        $repoInfo = gh api "repos/$Organization/$Repository" --jq '{default_branch: .default_branch, name: .name}' | ConvertFrom-Json
        
        return @{
            Name = $repoInfo.name
            DefaultBranch = $repoInfo.default_branch
            IsNotMaster = ($repoInfo.default_branch -ne "master")
        }
    }
    catch {
        Write-Warning "Error checking repository $Repository`: $_"
        return @{
            Name = $Repository
            DefaultBranch = "ERROR"
            IsNotMaster = $null
        }
    }
}

# Main script execution
Write-Host "Starting default branch check for non-master repositories..." -ForegroundColor Green
Write-Host "Organization: $GitHubOrganization" -ForegroundColor Cyan
Write-Host "CSV File: $CsvFilePath" -ForegroundColor Cyan

# Check if CSV file exists
if (-not (Test-Path $CsvFilePath)) {
    Write-Error "CSV file not found: $CsvFilePath"
    exit 1
}

# Check if GitHub CLI is installed
try {
    $ghVersion = gh --version
    Write-Host "GitHub CLI detected: $($ghVersion.Split("`n")[0])" -ForegroundColor Green
}
catch {
    Write-Error "GitHub CLI (gh) is not installed or not in PATH. Please install it from https://cli.github.com/"
    exit 1
}

# Set the GitHub token
$env:GH_TOKEN = $GitHubToken

# Test GitHub authentication
try {
    $user = gh api user --jq '.login'
    Write-Host "Authenticated as: $user" -ForegroundColor Green
}
catch {
    Write-Error "GitHub authentication failed. Please check your token."
    exit 1
}

# Read repositories from CSV file
Write-Host "`nReading repositories from CSV file..." -ForegroundColor Yellow
$repositories = Get-Content $CsvFilePath | ForEach-Object { $_.Trim('"') } | Where-Object { $_ -ne "" }

Write-Host "Found $($repositories.Count) repositories to check" -ForegroundColor Cyan

# Initialize arrays to store results
$nonMasterRepositories = @()
$masterRepositories = @()
$errorRepositories = @()

# Counter for progress
$counter = 0
$total = $repositories.Count

# Check each repository
foreach ($repo in $repositories) {
    $counter++
    $percentComplete = [math]::Round(($counter / $total) * 100, 1)
    
    Write-Progress -Activity "Checking repository default branches" -Status "Processing $repo ($counter of $total)" -PercentComplete $percentComplete
    Write-Host "[$counter/$total] Checking repository: $repo" -ForegroundColor White
    
    $repoInfo = Get-RepositoryDefaultBranch -Organization $GitHubOrganization -Repository $repo -Token $GitHubToken
    
    if ($repoInfo.IsNotMaster -eq $true) {
        $nonMasterRepositories += $repoInfo
        Write-Host "  ✓ Non-master default branch: $repo (default: $($repoInfo.DefaultBranch))" -ForegroundColor Yellow
    }
    elseif ($repoInfo.IsNotMaster -eq $false) {
        $masterRepositories += $repoInfo
        Write-Host "  ✓ Master default branch: $repo" -ForegroundColor Green
    }
    else {
        $errorRepositories += $repoInfo
        Write-Host "  ⚠ Error checking repository: $repo" -ForegroundColor Red
    }
    
    # Small delay to avoid rate limiting
    Start-Sleep -Milliseconds 100
}

Write-Progress -Activity "Checking repository default branches" -Completed

# Display results
Write-Host "`n" + "="*80 -ForegroundColor Cyan
Write-Host "DEFAULT BRANCH CHECK RESULTS" -ForegroundColor Cyan
Write-Host "="*80 -ForegroundColor Cyan

Write-Host "`nREPOSITORIES WITH NON-MASTER DEFAULT BRANCH ($($nonMasterRepositories.Count)):" -ForegroundColor Yellow
if ($nonMasterRepositories.Count -eq 0) {
    Write-Host "  All repositories use 'master' as default branch!" -ForegroundColor Green
}
else {
    foreach ($repo in $nonMasterRepositories) {
        Write-Host "  • $($repo.Name) → $($repo.DefaultBranch)" -ForegroundColor Yellow
    }
}

Write-Host "`nREPOSITORIES WITH MASTER DEFAULT BRANCH ($($masterRepositories.Count)):" -ForegroundColor Green
if ($masterRepositories.Count -gt 0) {
    if ($masterRepositories.Count -le 20) {
        # Show all if 20 or fewer
        foreach ($repo in $masterRepositories) {
            Write-Host "  • $($repo.Name)" -ForegroundColor Green
        }
    }
    else {
        # Show first 20 if more than 20
        Write-Host "  First 20 repositories with 'master' default branch:" -ForegroundColor Gray
        $masterRepositories | Select-Object -First 20 | ForEach-Object {
            Write-Host "  • $($_.Name)" -ForegroundColor Green
        }
        Write-Host "  ... and $($masterRepositories.Count - 20) more" -ForegroundColor Gray
    }
}

if ($errorRepositories.Count -gt 0) {
    Write-Host "`nERROR REPOSITORIES ($($errorRepositories.Count)):" -ForegroundColor Red
    foreach ($repo in $errorRepositories) {
        Write-Host "  • $($repo.Name)" -ForegroundColor Red
    }
}

# Export results to files
$timestamp = Get-Date -Format "yyyyMMdd_HHmmss"
$outputDir = Split-Path $CsvFilePath -Parent

if ($nonMasterRepositories.Count -gt 0) {
    # Export detailed CSV with repository name and default branch
    $nonMasterRepoFile = Join-Path $outputDir "non-master-default-branch_$timestamp.csv"
    $csvContent = @("Repository,DefaultBranch")
    $csvContent += $nonMasterRepositories | ForEach-Object { "`"$($_.Name)`",`"$($_.DefaultBranch)`"" }
    $csvContent | Out-File -FilePath $nonMasterRepoFile -Encoding UTF8
    Write-Host "`nNon-master default branch repositories saved to: $nonMasterRepoFile" -ForegroundColor Cyan
    
    # Also create a simple list for easy consumption
    $simpleListFile = Join-Path $outputDir "non-master-repositories-list_$timestamp.txt"
    $nonMasterRepositories | ForEach-Object { $_.Name } | Out-File -FilePath $simpleListFile -Encoding UTF8
    Write-Host "Simple repository list saved to: $simpleListFile" -ForegroundColor Cyan
}

# Create summary report
$summaryFile = Join-Path $outputDir "default-branch-check-summary_$timestamp.txt"
$summary = @"
Default Branch Check Summary - $(Get-Date)
==========================================

Total repositories checked: $total
Repositories with non-master default branch: $($nonMasterRepositories.Count)
Repositories with master default branch: $($masterRepositories.Count)
Error repositories: $($errorRepositories.Count)

Repositories with Non-Master Default Branch:
$($nonMasterRepositories | ForEach-Object { "• $($_.Name) → $($_.DefaultBranch)" } | Out-String)

Default Branch Distribution:
$($nonMasterRepositories | Group-Object DefaultBranch | Sort-Object Count -Descending | ForEach-Object { "• $($_.Name): $($_.Count) repositories" } | Out-String)

Error Repositories:
$($errorRepositories | ForEach-Object { "• $($_.Name)" } | Out-String)
"@

$summary | Out-File -FilePath $summaryFile -Encoding UTF8
Write-Host "Summary report saved to: $summaryFile" -ForegroundColor Cyan

# Display branch distribution summary
if ($nonMasterRepositories.Count -gt 0) {
    Write-Host "`nDEFAULT BRANCH DISTRIBUTION:" -ForegroundColor Cyan
    $branchGroups = $nonMasterRepositories | Group-Object DefaultBranch | Sort-Object Count -Descending
    foreach ($group in $branchGroups) {
        Write-Host "  $($group.Name): $($group.Count) repositories" -ForegroundColor White
    }
}

Write-Host "`nScript completed!" -ForegroundColor Green
Write-Host "Found $($nonMasterRepositories.Count) repositories with non-master default branches out of $total total repositories." -ForegroundColor Cyan
