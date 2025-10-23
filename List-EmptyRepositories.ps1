<#
.SYNOPSIS
    Identifies and lists empty repositories in a GitHub organization
.DESCRIPTION
    This script reads repository names from a CSV file and checks each repository to determine
    if it's empty (has no commits or content). It identifies repositories that may need cleanup
    or have failed migration. Requires GitHub CLI (gh) to be installed and authenticated.
.PARAMETER CsvFilePath
    Path to CSV file containing repository names to check
.PARAMETER GitHubOrganization
    The GitHub organization where the repositories are located
.PARAMETER GitHubToken
    Personal Access Token for GitHub with read access to repositories
.EXAMPLE
    .\List-EmptyRepositories.ps1 -CsvFilePath "allrepos.csv" -GitHubOrganization "myorg" -GitHubToken "ghp_xxx"
#>

param(
    [Parameter(Mandatory=$true)]
    [string]$CsvFilePath,
    
    [Parameter(Mandatory=$true)]
    [string]$GitHubOrganization,
    
    [Parameter(Mandatory=$true)]
    [string]$GitHubToken
)

# Function to check if a repository is empty
function Test-RepositoryEmpty {
    param(
        [string]$Organization,
        [string]$Repository,
        [string]$Token
    )
    
    try {
        # Set the GitHub token for authentication
        $env:GH_TOKEN = $Token
        
        # Get repository information including size and default branch
        $repoInfo = gh api "repos/$Organization/$Repository" --jq '{size: .size, default_branch: .default_branch, has_issues: .has_issues, has_projects: .has_projects, has_wiki: .has_wiki}' | ConvertFrom-Json
        
        # Check if repository size is 0 (indicates no content)
        if ($repoInfo.size -eq 0) {
            return $true
        }
        
        # Additional check: try to get the contents of the repository root
        try {
            $contents = gh api "repos/$Organization/$Repository/contents" 2>$null
            if ($contents -eq "[]" -or [string]::IsNullOrWhiteSpace($contents)) {
                return $true
            }
        }
        catch {
            # If we can't get contents, assume it's empty
            return $true
        }
        
        return $false
    }
    catch {
        Write-Warning "Error checking repository $Repository`: $_"
        return $null
    }
}

# Main script execution
Write-Host "Starting empty repository check..." -ForegroundColor Green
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
$emptyRepositories = @()
$nonEmptyRepositories = @()
$errorRepositories = @()

# Counter for progress
$counter = 0
$total = $repositories.Count

# Check each repository
foreach ($repo in $repositories) {
    $counter++
    $percentComplete = [math]::Round(($counter / $total) * 100, 1)
    
    Write-Progress -Activity "Checking repositories" -Status "Processing $repo ($counter of $total)" -PercentComplete $percentComplete
    Write-Host "[$counter/$total] Checking repository: $repo" -ForegroundColor White
    
    $isEmpty = Test-RepositoryEmpty -Organization $GitHubOrganization -Repository $repo -Token $GitHubToken
    
    if ($isEmpty -eq $true) {
        $emptyRepositories += $repo
        Write-Host "  ✓ Empty repository found: $repo" -ForegroundColor Red
    }
    elseif ($isEmpty -eq $false) {
        $nonEmptyRepositories += $repo
        Write-Host "  ✓ Repository has content: $repo" -ForegroundColor Green
    }
    else {
        $errorRepositories += $repo
        Write-Host "  ⚠ Error checking repository: $repo" -ForegroundColor Yellow
    }
    
    # Small delay to avoid rate limiting
    Start-Sleep -Milliseconds 100
}

Write-Progress -Activity "Checking repositories" -Completed

# Display results
Write-Host "`n" + "="*60 -ForegroundColor Cyan
Write-Host "REPOSITORY CHECK RESULTS" -ForegroundColor Cyan
Write-Host "="*60 -ForegroundColor Cyan

Write-Host "`nEMPTY REPOSITORIES ($($emptyRepositories.Count)):" -ForegroundColor Red
if ($emptyRepositories.Count -eq 0) {
    Write-Host "  No empty repositories found!" -ForegroundColor Green
}
else {
    foreach ($repo in $emptyRepositories) {
        Write-Host "  • $repo" -ForegroundColor Red
    }
}

Write-Host "`nNON-EMPTY REPOSITORIES ($($nonEmptyRepositories.Count)):" -ForegroundColor Green
if ($nonEmptyRepositories.Count -gt 0) {
    Write-Host "  First 10 repositories with content:" -ForegroundColor Gray
    $nonEmptyRepositories | Select-Object -First 10 | ForEach-Object {
        Write-Host "  • $_" -ForegroundColor Green
    }
    if ($nonEmptyRepositories.Count -gt 10) {
        Write-Host "  ... and $($nonEmptyRepositories.Count - 10) more" -ForegroundColor Gray
    }
}

if ($errorRepositories.Count -gt 0) {
    Write-Host "`nERROR REPOSITORIES ($($errorRepositories.Count)):" -ForegroundColor Yellow
    foreach ($repo in $errorRepositories) {
        Write-Host "  • $repo" -ForegroundColor Yellow
    }
}

# Export results to files
$timestamp = Get-Date -Format "yyyyMMdd_HHmmss"
$outputDir = Split-Path $CsvFilePath -Parent

if ($emptyRepositories.Count -gt 0) {
    $emptyRepoFile = Join-Path $outputDir "empty-repositories_$timestamp.csv"
    $emptyRepositories | ForEach-Object { "`"$_`"" } | Out-File -FilePath $emptyRepoFile -Encoding UTF8
    Write-Host "`nEmpty repositories list saved to: $emptyRepoFile" -ForegroundColor Cyan
}

$summaryFile = Join-Path $outputDir "repository-check-summary_$timestamp.txt"
$summary = @"
Repository Check Summary - $(Get-Date)
==========================================

Total repositories checked: $total
Empty repositories: $($emptyRepositories.Count)
Non-empty repositories: $($nonEmptyRepositories.Count)
Error repositories: $($errorRepositories.Count)

Empty Repositories:
$($emptyRepositories | ForEach-Object { "• $_" } | Out-String)

Error Repositories:
$($errorRepositories | ForEach-Object { "• $_" } | Out-String)
"@

$summary | Out-File -FilePath $summaryFile -Encoding UTF8
Write-Host "Summary report saved to: $summaryFile" -ForegroundColor Cyan

Write-Host "`nScript completed!" -ForegroundColor Green
