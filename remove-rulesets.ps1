<#
.SYNOPSIS
    Removes all rulesets from repositories with a specific prefix
.DESCRIPTION
    This script removes all GitHub rulesets from repositories that start with a specified prefix.
    It can read repository names from a CSV file or list all repositories in the organization.
    Supports dry-run mode to preview changes before execution. Uses GitHub CLI for operations.
.PARAMETER Organization
    The GitHub organization where the repositories are located
.PARAMETER RepositoryPrefix
    The prefix to filter repositories. Only repositories starting with this prefix will be processed.
.PARAMETER CsvFile
    Path to CSV file containing repository names (default: migrated-repositories.csv)
.PARAMETER DryRun
    If specified, shows what would be done without making any changes (default: false)
.PARAMETER VerboseOutput
    Enable detailed verbose output (default: false)
.EXAMPLE
    .\remove-rulesets.ps1 -Organization "myorg" -RepositoryPrefix "TMP"
.EXAMPLE
    .\remove-rulesets.ps1 -Organization "myorg" -RepositoryPrefix "ARCH-" -DryRun -VerboseOutput
#>

param(
    [Parameter(Mandatory = $true)]
    [string]$Organization,
    
    [Parameter(Mandatory = $true)]
    [string]$RepositoryPrefix,
    
    [Parameter(Mandatory = $false)]
    [string]$CsvFile,  
    
    [Parameter(Mandatory = $false)]
    [switch]$DryRun = $false,  # If set, only shows what would be done without actually doing it
    
    [Parameter(Mandatory = $false)]
    [switch]$VerboseOutput = $false  # Enable verbose output
)

# Function to write colored output
function Write-ColorOutput($ForegroundColor, $Message) {
    $fc = $host.UI.RawUI.ForegroundColor
    $host.UI.RawUI.ForegroundColor = $ForegroundColor
    Write-Host $Message
    $host.UI.RawUI.ForegroundColor = $fc
}

# Function to log messages
function Write-Log($Message, $Level = "INFO") {
    $timestamp = Get-Date -Format "yyyy-MM-dd HH:mm:ss"
    $logMessage = "[$timestamp] [$Level] $Message"
    
    switch ($Level) {
        "ERROR" { Write-ColorOutput Red $logMessage }
        "WARNING" { Write-ColorOutput Yellow $logMessage }
        "SUCCESS" { Write-ColorOutput Green $logMessage }
        "INFO" { Write-ColorOutput Cyan $logMessage }
        default { Write-Host $logMessage }
    }
    
    # Also write to log file
    $logMessage | Out-File -FilePath "remove-rulesets.log" -Append
}

# Function to check if GitHub CLI is installed and authenticated
function Test-GitHubCLI {
    try {
        $null = Get-Command gh -ErrorAction Stop
        Write-Log "GitHub CLI found"
    }
    catch {
        Write-Log "GitHub CLI (gh) is not installed or not in PATH" "ERROR"
        Write-Log "Please install GitHub CLI from: https://cli.github.com/" "ERROR"
        return $false
    }
    
    try {
        $authStatus = gh auth status 2>&1
        if ($LASTEXITCODE -ne 0) {
            Write-Log "GitHub CLI is not authenticated" "ERROR"
            Write-Log "Please run: gh auth login" "ERROR"
            return $false
        }
        Write-Log "GitHub CLI is authenticated" "SUCCESS"
        return $true
    }
    catch {
        Write-Log "Failed to check GitHub CLI authentication status" "ERROR"
        return $false
    }
}

# Function to get all rulesets for a repository
function Get-RepositoryRulesets($repoName) {
    try {
        $rulesets = gh api "repos/$Organization/$repoName/rulesets" --jq '.[].id' 2>$null
        if ($LASTEXITCODE -eq 0 -and $rulesets) {
            return $rulesets -split "`n" | Where-Object { $_ -ne "" }
        }
        return @()
    }
    catch {
        Write-Log "Failed to get rulesets for $repoName`: $($_.Exception.Message)" "ERROR"
        return @()
    }
}

# Function to delete a ruleset
function Remove-Ruleset($repoName, $rulesetId) {
    try {
        if ($DryRun) {
            Write-Log "[DRY RUN] Would delete ruleset $rulesetId from $repoName" "INFO"
            return $true
        }
        
        gh api --method DELETE "repos/$Organization/$repoName/rulesets/$rulesetId" 2>$null
        if ($LASTEXITCODE -eq 0) {
            Write-Log "Successfully deleted ruleset $rulesetId from $repoName" "SUCCESS"
            return $true
        }
        else {
            Write-Log "Failed to delete ruleset $rulesetId from $repoName" "ERROR"
            return $false
        }
    }
    catch {
        Write-Log "Exception deleting ruleset $rulesetId from $repoName`: $($_.Exception.Message)" "ERROR"
        return $false
    }
}

# Function to process a single repository
function Process-Repository($repoName) {
    Write-Log "Processing repository: $repoName" "INFO"
    
    # Check if repository exists
    try {
        $repoInfo = gh api "repos/$Organization/$repoName" 2>$null
        if ($LASTEXITCODE -ne 0) {
            Write-Log "Repository $repoName not found or not accessible" "WARNING"
            return @{ Processed = $false; Reason = "Repository not found" }
        }
    }
    catch {
        Write-Log "Failed to access repository $repoName`: $($_.Exception.Message)" "ERROR"
        return @{ Processed = $false; Reason = "Access error" }
    }
    
    # Get rulesets
    $rulesets = Get-RepositoryRulesets $repoName
    
    if ($rulesets.Count -eq 0) {
        Write-Log "No rulesets found for $repoName" "INFO"
        return @{ Processed = $true; RulesetsRemoved = 0; Reason = "No rulesets" }
    }
    
    Write-Log "Found $($rulesets.Count) ruleset(s) for $repoName" "INFO"
    
    $removedCount = 0
    $failedCount = 0
    
    foreach ($rulesetId in $rulesets) {
        if ($VerboseOutput) {
            Write-Log "Attempting to remove ruleset $rulesetId from $repoName" "INFO"
        }
        
        if (Remove-Ruleset $repoName $rulesetId) {
            $removedCount++
        }
        else {
            $failedCount++
        }
    }
    
    return @{ 
        Processed = $true
        RulesetsRemoved = $removedCount
        RulesetsFailed = $failedCount
        TotalRulesets = $rulesets.Count
    }
}

# Main execution
Write-Log "Starting repository ruleset removal script" "INFO"
Write-Log "Organization: $Organization" "INFO"
Write-Log "Repository Prefix: $RepositoryPrefix" "INFO"
Write-Log "CSV File: $CsvFile" "INFO"
Write-Log "Dry Run: $DryRun" "INFO"
Write-Log "Verbose Output: $VerboseOutput" "INFO"

# Check prerequisites
if (-not (Test-GitHubCLI)) {
    Write-Log "Prerequisites not met. Exiting." "ERROR"
    exit 1
}

# Check if CSV file exists
if (-not (Test-Path $CsvFile)) {
    Write-Log "CSV file '$CsvFile' not found" "ERROR"
    exit 1
}

# Read repositories with specified prefix from CSV
Write-Log "Reading repositories with prefix '$RepositoryPrefix' from $CsvFile" "INFO"
try {
    $allRepos = Get-Content $CsvFile | Where-Object { $_ -match "^`"$RepositoryPrefix" } | ForEach-Object { $_.Trim('"') }
    Write-Log "Found $($allRepos.Count) repositories with prefix '$RepositoryPrefix' in CSV" "INFO"
}
catch {
    Write-Log "Failed to read CSV file: $($_.Exception.Message)" "ERROR"
    exit 1
}

if ($allRepos.Count -eq 0) {
    Write-Log "No repositories with prefix '$RepositoryPrefix' found in CSV file" "WARNING"
    exit 0
}

# Process repositories
$stats = @{
    Total = $allRepos.Count
    Processed = 0
    NotFound = 0
    TotalRulesetsRemoved = 0
    TotalRulesetsFailed = 0
    Errors = 0
}

Write-Log "Processing $($allRepos.Count) repositories with prefix '$RepositoryPrefix'..." "INFO"

foreach ($repo in $allRepos) {
    Write-Log "=" * 60 "INFO"
    
    $result = Process-Repository $repo
    
    if ($result.Processed) {
        $stats.Processed++
        $stats.TotalRulesetsRemoved += $result.RulesetsRemoved
        if ($result.RulesetsFailed) {
            $stats.TotalRulesetsFailed += $result.RulesetsFailed
        }
    }
    else {
        if ($result.Reason -eq "Repository not found") {
            $stats.NotFound++
        }
        else {
            $stats.Errors++
        }
    }
    
    # Add a small delay to avoid rate limiting
    Start-Sleep -Milliseconds 500
}

# Print summary
Write-Log "=" * 60 "INFO"
Write-Log "SUMMARY REPORT" "INFO"
Write-Log "=" * 60 "INFO"
Write-Log "Total repositories with prefix '$RepositoryPrefix': $($stats.Total)" "INFO"
Write-Log "Successfully processed: $($stats.Processed)" "SUCCESS"
Write-Log "Repositories not found: $($stats.NotFound)" "WARNING"
Write-Log "Repositories with errors: $($stats.Errors)" "ERROR"
Write-Log "Total rulesets removed: $($stats.TotalRulesetsRemoved)" "SUCCESS"
Write-Log "Total rulesets failed to remove: $($stats.TotalRulesetsFailed)" "ERROR"

if ($DryRun) {
    Write-Log "" "INFO"
    Write-Log "This was a DRY RUN - no actual changes were made" "WARNING"
    Write-Log "Remove the -DryRun parameter to perform actual deletions" "INFO"
}
