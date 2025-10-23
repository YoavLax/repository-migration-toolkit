<#
.SYNOPSIS
    Adds repositories from a CSV file to a specified GitHub team with chosen permissions
.DESCRIPTION
    This script reads repository names from a CSV file and adds each repository to a specified
    GitHub team with the permissions you define (pull, triage, push, maintain, or admin).
    Requires GitHub CLI (gh) to be installed and authenticated.
.PARAMETER CsvFilePath
    Path to CSV file containing repository names (one per line)
.PARAMETER GitHubOrganization
    The GitHub organization where the repositories and team exist
.PARAMETER GitHubToken
    Personal Access Token for GitHub with appropriate permissions
.PARAMETER TeamName
    The name of the GitHub team to add repositories to
.PARAMETER Permission
    Permission level to grant the team (pull, triage, push, maintain, or admin). Default is admin.
.PARAMETER WhatIf
    If specified, shows what would be done without making any changes
.EXAMPLE
    .\add-repos-to-team.ps1 -CsvFilePath "repos.csv" -GitHubOrganization "myorg" -GitHubToken "ghp_xxx" -TeamName "developers" -Permission "push"
.EXAMPLE
    .\add-repos-to-team.ps1 -CsvFilePath "repos.csv" -GitHubOrganization "myorg" -GitHubToken "ghp_xxx" -TeamName "admins" -WhatIf
#>

param(
    [Parameter(Mandatory=$true)]
    [string]$CsvFilePath,
    
    [Parameter(Mandatory=$true)]
    [string]$GitHubOrganization,
    
    [Parameter(Mandatory=$true)]
    [string]$GitHubToken,
    
    [Parameter(Mandatory=$true)]
    [string]$TeamName,
    
    [ValidateSet("pull", "triage", "push", "maintain", "admin")]
    [string]$Permission = "admin",
    
    [switch]$WhatIf
)

# Function to log messages with timestamp
function Write-Log {
    param([string]$Message, [string]$Level = "INFO")
    $timestamp = Get-Date -Format "yyyy-MM-dd HH:mm:ss"
    Write-Host "[$timestamp] [$Level] $Message"
}

# Function to setup GitHub authentication with token
function Set-GitHubAuthentication {
    param([string]$Token)
    
    if (-not [string]::IsNullOrEmpty($Token)) {
        Write-Log "Setting up GitHub authentication with provided token..." "INFO"
        $env:GITHUB_TOKEN = $Token
        Write-Log "GitHub token has been set in environment variables." "SUCCESS"
        return $true
    }
    else {
        Write-Log "No GitHub token provided." "WARNING"
        return $false
    }
}

# Function to check if GitHub CLI is available and authenticated
function Test-GitHubCLI {
    try {
        $authStatus = gh auth status 2>&1
        if ($LASTEXITCODE -ne 0) {
            Write-Log "GitHub CLI is not authenticated with existing credentials." "WARNING"
            return $false
        }
        Write-Log "GitHub CLI is authenticated and ready." "SUCCESS"
        return $true
    }
    catch {
        Write-Log "GitHub CLI is not installed or not available in PATH." "ERROR"
        return $false
    }
}

# Function to check if team exists
function Test-GitHubTeam {
    param([string]$Org, [string]$Team)
    
    try {
        $teamInfo = gh api "/orgs/$Org/teams/$Team" 2>&1
        if ($LASTEXITCODE -eq 0) {
            Write-Log "Team '$Team' exists in organization '$Org'." "SUCCESS"
            return $true
        }
        else {
            Write-Log "Team '$Team' does not exist in organization '$Org'." "ERROR"
            return $false
        }
    }
    catch {
        Write-Log "Error checking team existence: $_" "ERROR"
        return $false
    }
}

# Function to check if repository exists
function Test-GitHubRepository {
    param([string]$Org, [string]$Repo)
    
    try {
        $repoInfo = gh api "/repos/$Org/$Repo" 2>&1
        if ($LASTEXITCODE -eq 0) {
            return $true
        }
        else {
            return $false
        }
    }
    catch {
        return $false
    }
}

# Function to add repository to team
function Add-RepositoryToTeam {
    param([string]$Org, [string]$Team, [string]$Repo, [string]$Permission)
    
    try {
        if ($WhatIf) {
            Write-Log "WHATIF: Would add repository '$Repo' to team '$Team' with '$Permission' permission." "INFO"
            return $true
        }
        
        $result = gh api -X PUT "/orgs/$Org/teams/$Team/repos/$Org/$Repo" -f permission=$Permission 2>&1
        if ($LASTEXITCODE -eq 0) {
            Write-Log "Successfully added repository '$Repo' to team '$Team' with '$Permission' permission." "SUCCESS"
            return $true
        }
        else {
            Write-Log "Failed to add repository '$Repo' to team '$Team'. Error: $result" "ERROR"
            return $false
        }
    }
    catch {
        Write-Log "Exception adding repository '$Repo' to team '$Team': $_" "ERROR"
        return $false
    }
}

# Main script execution
Write-Log "Starting repository assignment to team script..." "INFO"
Write-Log "Parameters: CsvFile='$CsvFilePath', Organization='$GitHubOrganization', Team='$TeamName', Permission='$Permission', WhatIf=$WhatIf" "INFO"

# Setup GitHub authentication with token
Set-GitHubAuthentication -Token $GitHubToken

# Check if GitHub CLI is available and authenticated
if (-not (Test-GitHubCLI)) {
    Write-Log "GitHub CLI authentication failed. Attempting to use token authentication..." "WARNING"
    if ([string]::IsNullOrEmpty($GitHubToken)) {
        Write-Log "No GitHub token provided and CLI auth failed. Exiting." "ERROR"
        exit 1
    }
    Write-Log "Proceeding with token-based authentication..." "INFO"
}

# Check if CSV file exists
if (-not (Test-Path $CsvFilePath)) {
    Write-Log "CSV file '$CsvFilePath' not found." "ERROR"
    exit 1
}

# Validate team exists
if (-not (Test-GitHubTeam -Org $GitHubOrganization -Team $TeamName)) {
    Write-Log "Team '$TeamName' does not exist in organization '$GitHubOrganization'." "ERROR"
    exit 1
}

# Read repositories from CSV file
Write-Log "Reading repositories from '$CsvFilePath'..." "INFO"
try {
    $repositories = Get-Content $CsvFilePath | ForEach-Object {
        # Remove quotes and trim whitespace
        $_.Trim('"').Trim()
    } | Where-Object { $_ -ne "" }
    
    Write-Log "Found $($repositories.Count) repositories in the CSV file." "INFO"
}
catch {
    Write-Log "Error reading CSV file: $_" "ERROR"
    exit 1
}

# Process each repository
$successCount = 0
$failCount = 0
$notFoundCount = 0

Write-Log "Starting to process repositories..." "INFO"

foreach ($repo in $repositories) {
    Write-Log "Processing repository: $repo" "INFO"
    
    # Check if repository exists
    if (-not (Test-GitHubRepository -Org $GitHubOrganization -Repo $repo)) {
        Write-Log "Repository '$repo' does not exist in organization '$GitHubOrganization'. Skipping." "WARNING"
        $notFoundCount++
        continue
    }
    
    # Add repository to team
    if (Add-RepositoryToTeam -Org $GitHubOrganization -Team $TeamName -Repo $repo -Permission $Permission) {
        $successCount++
        Write-Log "Successfully added repository '$repo' to team '$TeamName' with '$Permission' permissions." "SUCCESS"
    }
    else {
        Write-Log "Failed to add repository '$repo' to team '$TeamName'." "ERROR"
        $failCount++
    }
    
    # Add a small delay to avoid rate limiting
    Start-Sleep -Milliseconds 100
}

# Summary
Write-Log "========== SUMMARY ==========" "INFO"
Write-Log "Total repositories in CSV: $($repositories.Count)" "INFO"
Write-Log "Successfully added to '$TeamName' team: $successCount" "SUCCESS"
Write-Log "Failed to add: $failCount" "ERROR"
Write-Log "Repositories not found: $notFoundCount" "WARNING"
Write-Log "==============================" "INFO"

if ($failCount -gt 0) {
    Write-Log "Script completed with errors. Check the log for details." "WARNING"
    exit 1
}
else {
    Write-Log "Script completed successfully!" "SUCCESS"
    exit 0
}
