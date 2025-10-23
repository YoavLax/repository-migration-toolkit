<#
.SYNOPSIS
    Migrates empty repositories from Bitbucket Server to GitHub
.DESCRIPTION
    This script reads a list of empty repository names from a CSV file and migrates each one
    from Bitbucket Server to GitHub by calling the MigrateSingleBBtoGH.ps1 script for each repository.
    It parses repository names to extract project and repository information, handles errors gracefully,
    and provides detailed progress reporting.
.PARAMETER EmptyRepositoriesCsvPath
    Path to CSV file containing empty repository names to migrate
.PARAMETER MigrationScriptPath
    Path to the MigrateSingleBBtoGH.ps1 script
.PARAMETER BitbucketUrl
    The base URL of your Bitbucket Server instance
.PARAMETER GitHubOrganization
    The GitHub organization where repositories will be created
.PARAMETER BitbucketToken
    Personal Access Token for Bitbucket Server
.PARAMETER GitHubToken
    Personal Access Token for GitHub
.PARAMETER TempDirectory
    Temporary directory for cloning repositories (default: .\temp)
.PARAMETER RulesetFile
    Path to GitHub ruleset JSON file to apply (default: .\SN.json)
.PARAMETER IncludeProjectPrefix
    Include Bitbucket project key as prefix in GitHub repository name (default: true)
.PARAMETER Private
    Create repositories as private (default: true)
.PARAMETER DryRun
    If true, shows what would be migrated without actually migrating (default: false)
.PARAMETER DelayBetweenMigrations
    Seconds to wait between migrations (default: 5)
.EXAMPLE
    .\Migrate-EmptyRepositories.ps1 -EmptyRepositoriesCsvPath "empty.csv" -MigrationScriptPath ".\MigrateSingleBBtoGH.ps1" -BitbucketUrl "https://bitbucket.company.com" -GitHubOrganization "myorg" -BitbucketToken "token1" -GitHubToken "token2"
#>

param(
    [Parameter(Mandatory = $true)]
    [string]$EmptyRepositoriesCsvPath,
    
    [Parameter(Mandatory = $true)]
    [string]$MigrationScriptPath,
    
    [Parameter(Mandatory = $true)]
    [string]$BitbucketUrl,
    
    [Parameter(Mandatory = $true)]
    [string]$GitHubOrganization,
    
    [Parameter(Mandatory = $true)]
    [string]$BitbucketToken,
    
    [Parameter(Mandatory = $true)]
    [string]$GitHubToken,
    
    [string]$TempDirectory = (Join-Path $PWD "temp"),
    
    [string]$RulesetFile = ".\SN.json",
    
    [bool]$IncludeProjectPrefix = $true,
    
    [bool]$Private = $true,
    
    [bool]$DryRun = $false,
    
    [int]$DelayBetweenMigrations = 5
)

# Function to write log messages
function Write-Log {
    param(
        [string]$Message,
        [ValidateSet("INFO", "WARNING", "ERROR", "SUCCESS")]
        [string]$Level = "INFO"
    )
    
    $timestamp = Get-Date -Format "yyyy-MM-dd HH:mm:ss"
    $logMessage = "[$timestamp] [$Level] $Message"
    
    # Write to console with colors
    switch ($Level) {
        "INFO" { Write-Host $logMessage -ForegroundColor White }
        "WARNING" { Write-Host $logMessage -ForegroundColor Yellow }
        "ERROR" { Write-Host $logMessage -ForegroundColor Red }
        "SUCCESS" { Write-Host $logMessage -ForegroundColor Green }
    }
    
    # Also write to log file
    $logMessage | Out-File -FilePath "empty-repo-migration.log" -Append -Encoding UTF8
}

# Function to parse repository name into project and repository
function Parse-RepositoryName {
    param([string]$RepositoryName)
    
    # Look for the pattern PROJECT-repository
    if ($RepositoryName -match '^([A-Z]+[A-Z0-9]*)-(.+)$') {
        return @{
            Project = $matches[1]
            Repository = $matches[2]
            Success = $true
        }
    }
    # Handle special cases where there might not be a clear project prefix
    else {
        Write-Log "Could not parse project from repository name: $RepositoryName. Will try common patterns." -Level "WARNING"
        
        # Try some common project prefixes - customize this list based on your organization's project naming conventions
        $commonProjects = @()
        
        foreach ($project in $commonProjects) {
            if ($RepositoryName.StartsWith("$project-")) {
                return @{
                    Project = $project
                    Repository = $RepositoryName.Substring($project.Length + 1)
                    Success = $true
                }
            }
        }
        
        # If no pattern matches, return without a default project
        return @{
            Project = ""  # No default project - user should specify
            Repository = $RepositoryName
            Success = $false
        }
    }
}

# Main script execution
Write-Log "Starting empty repository migration process..." -Level "INFO"
Write-Log "Empty Repositories CSV: $EmptyRepositoriesCsvPath" -Level "INFO"
Write-Log "Migration Script: $MigrationScriptPath" -Level "INFO"
Write-Log "Dry Run Mode: $DryRun" -Level "INFO"

# Check if CSV file exists
if (-not (Test-Path $EmptyRepositoriesCsvPath)) {
    Write-Log "Empty repositories CSV file not found: $EmptyRepositoriesCsvPath" -Level "ERROR"
    exit 1
}

# Check if migration script exists
if (-not (Test-Path $MigrationScriptPath)) {
    Write-Log "Migration script not found: $MigrationScriptPath" -Level "ERROR"
    exit 1
}

# Read empty repositories from CSV file
Write-Log "Reading empty repositories from CSV file..." -Level "INFO"
$emptyRepositories = Get-Content $EmptyRepositoriesCsvPath | ForEach-Object { $_.Trim('"') } | Where-Object { $_ -ne "" }

Write-Log "Found $($emptyRepositories.Count) empty repositories to migrate" -Level "INFO"

# Initialize tracking variables
$successCount = 0
$failureCount = 0
$skippedCount = 0
$failedRepositories = @()

# Process each empty repository
$counter = 0
foreach ($repoName in $emptyRepositories) {
    $counter++
    Write-Log "[$counter/$($emptyRepositories.Count)] Processing repository: $repoName" -Level "INFO"
    
    # Parse repository name to extract project and repository
    $parseResult = Parse-RepositoryName -RepositoryName $repoName
    
    if (-not $parseResult.Success) {
        Write-Log "Using default project '$($parseResult.Project)' for repository '$repoName' (could not auto-detect project)" -Level "WARNING"
    }
    
    $bitbucketProject = $parseResult.Project
    $bitbucketRepository = $parseResult.Repository
    
    Write-Log "  Project: $bitbucketProject" -Level "INFO"
    Write-Log "  Repository: $bitbucketRepository" -Level "INFO"
    
    if ($DryRun) {
        Write-Log "  [DRY RUN] Would migrate: $bitbucketProject/$bitbucketRepository -> $GitHubOrganization/$repoName" -Level "INFO"
        $successCount++
    }
    else {
        try {
            # Prepare migration command parameters
            $migrationParams = @{
                BitbucketUrl = $BitbucketUrl
                BitbucketProject = $bitbucketProject
                BitbucketRepository = $bitbucketRepository
                GitHubOrganization = $GitHubOrganization
                GitHubRepositoryName = $repoName
                BitbucketToken = $BitbucketToken
                GitHubToken = $GitHubToken
                TempDirectory = $TempDirectory
                RulesetFile = $RulesetFile
                IncludeProjectPrefix = $IncludeProjectPrefix
                Private = $Private
                LogFile = "empty-repo-migration-$repoName.log"
            }
            
            Write-Log "  Starting migration..." -Level "INFO"
            
            # Call the migration script
            & $MigrationScriptPath @migrationParams
            
            if ($LASTEXITCODE -eq 0) {
                Write-Log "  ✓ Successfully migrated: $repoName" -Level "SUCCESS"
                $successCount++
            }
            else {
                Write-Log "  ✗ Migration failed for: $repoName (Exit code: $LASTEXITCODE)" -Level "ERROR"
                $failureCount++
                $failedRepositories += $repoName
            }
        }
        catch {
            Write-Log "  ✗ Exception during migration of $repoName`: $_" -Level "ERROR"
            $failureCount++
            $failedRepositories += $repoName
        }
        
        # Add delay between migrations to avoid overwhelming the servers
        if ($counter -lt $emptyRepositories.Count) {
            Write-Log "  Waiting $DelayBetweenMigrations seconds before next migration..." -Level "INFO"
            Start-Sleep -Seconds $DelayBetweenMigrations
        }
    }
    
    Write-Log "  Completed processing: $repoName`n" -Level "INFO"
}

# Display final summary
Write-Log "`n" + "="*70 -Level "INFO"
Write-Log "EMPTY REPOSITORY MIGRATION SUMMARY" -Level "INFO"
Write-Log "="*70 -Level "INFO"

Write-Log "Total repositories processed: $($emptyRepositories.Count)" -Level "INFO"
Write-Log "Successfully migrated: $successCount" -Level "SUCCESS"
Write-Log "Failed migrations: $failureCount" -Level "ERROR"
Write-Log "Skipped: $skippedCount" -Level "WARNING"

if ($failedRepositories.Count -gt 0) {
    Write-Log "`nFailed repositories:" -Level "ERROR"
    foreach ($repo in $failedRepositories) {
        Write-Log "  • $repo" -Level "ERROR"
    }
    
    # Export failed repositories to a file
    $timestamp = Get-Date -Format "yyyyMMdd_HHmmss"
    $failedRepoFile = "failed-empty-repo-migrations_$timestamp.csv"
    $failedRepositories | ForEach-Object { "`"$_`"" } | Out-File -FilePath $failedRepoFile -Encoding UTF8
    Write-Log "`nFailed repositories exported to: $failedRepoFile" -Level "INFO"
}

# Performance summary
$totalTime = (Get-Date) - (Get-Date).AddSeconds(-($counter * ($DelayBetweenMigrations + 30))) # Rough estimate
Write-Log "`nEstimated total time: $([math]::Round($totalTime.TotalMinutes, 1)) minutes" -Level "INFO"

if ($DryRun) {
    Write-Log "`nThis was a DRY RUN. No actual migrations were performed." -Level "WARNING"
    Write-Log "Remove the -DryRun parameter to perform actual migrations." -Level "INFO"
}
else {
    Write-Log "`nEmpty repository migration process completed!" -Level "SUCCESS"
}

Write-Log "Check individual migration logs for detailed information about each repository." -Level "INFO"
