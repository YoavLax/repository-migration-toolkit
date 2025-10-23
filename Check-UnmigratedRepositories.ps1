#Requires -Version 5.1

<#
.SYNOPSIS
    Lists all Bitbucket repositories that didn't migrate to GitHub
.DESCRIPTION
    This script loops through all Bitbucket projects, gets all repositories from each project,
    and checks if they exist in GitHub using the PROJECT-REPONAME naming convention.
    Creates a report of repositories per project that didn't migrate.
.PARAMETER BitbucketUrl
    The base URL of your Bitbucket Server instance (e.g., https://bitbucket.company.com)
.PARAMETER GitHubOrganization
    The GitHub organization where repositories should exist
.PARAMETER BitbucketToken
    Personal Access Token for Bitbucket Server
.PARAMETER GitHubToken
    Personal Access Token for GitHub
.PARAMETER OutputFile
    Path to output CSV file for unmigrated repositories (default: unmigrated-repositories.csv)
.PARAMETER MigratedOutputFile
    Path to output CSV file for migrated repositories (default: migrated-repositories.csv)
.PARAMETER LogFile
    Path to log file (default: unmigrated-check.log)
.PARAMETER ProjectFilter
    Optional filter for specific projects (comma-separated list)
.EXAMPLE
    .\Check-UnmigratedRepositories.ps1 -BitbucketUrl "https://bitbucket.company.com" -GitHubOrganization "my-org" -BitbucketToken "your-bb-token" -GitHubToken "your-gh-token"
.EXAMPLE
    .\Check-UnmigratedRepositories.ps1 -BitbucketUrl "https://bitbucket.company.com" -GitHubOrganization "my-org" -BitbucketToken "your-bb-token" -GitHubToken "your-gh-token" -ProjectFilter "PROJ1,PROJ2"
#>

param(
    [Parameter(Mandatory = $true)]
    [string]$BitbucketUrl,
    
    [Parameter(Mandatory = $true)]
    [string]$GitHubOrganization,
    
    [Parameter(Mandatory = $true)]
    [string]$BitbucketToken,
    
    [Parameter(Mandatory = $true)]
    [string]$GitHubToken,
    
    [Parameter(Mandatory = $false)]
    [string]$OutputFile = "unmigrated-repositories.csv",
    
    [Parameter(Mandatory = $false)]
    [string]$MigratedOutputFile = "migrated-repositories.csv",
    
    [Parameter(Mandatory = $false)]
    [string]$LogFile = "unmigrated-check.log",
    
    [Parameter(Mandatory = $false)]
    [string]$ProjectFilter = ""
)

# Global variables for tracking results
$Script:TotalProjects = 0
$Script:TotalRepositories = 0
$Script:UnmigratedRepositories = 0
$Script:MigratedRepositories = 0
$Script:ErrorCount = 0
$Script:UnmigratedReposList = @()
$Script:MigratedReposList = @()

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
    
    # Write to log file
    Add-Content -Path $LogFile -Value $logMessage
}

# Function to make REST API calls to Bitbucket
function Invoke-BitbucketAPI {
    param(
        [string]$Uri,
        [string]$Method = "GET",
        [hashtable]$Body = $null
    )
    
    try {
        # Handle different authentication methods for Bitbucket
        if ($BitbucketToken.Length -gt 0) {
            # Try to decode as base64 to see if it's username:password format
            try {
                $decoded = [System.Text.Encoding]::UTF8.GetString([System.Convert]::FromBase64String($BitbucketToken))
                if ($decoded -match '^(.+):(.+)$') {
                    # It's base64 encoded username:password, use Basic auth
                    $headers = @{
                        "Authorization" = "Basic $BitbucketToken"
                        "Content-Type" = "application/json"
                    }
                } else {
                    # Decoded but not username:password format, use as Bearer token
                    $headers = @{
                        "Authorization" = "Bearer $BitbucketToken"
                        "Content-Type" = "application/json"
                    }
                }
            } catch {
                # Not base64, assume it's a Personal Access Token
                $headers = @{
                    "Authorization" = "Bearer $BitbucketToken"
                    "Content-Type" = "application/json"
                }
            }
        } else {
            throw "Bitbucket token is required"
        }
        
        $params = @{
            Uri = $Uri
            Method = $Method
            Headers = $headers
        }
        
        if ($Body) {
            $params.Body = ($Body | ConvertTo-Json -Depth 10)
        }
        
        return Invoke-RestMethod @params
    }
    catch {
        Write-Log "Bitbucket API call failed: $Uri - $($_.Exception.Message)" -Level "ERROR"
        throw
    }
}

# Function to make REST API calls to GitHub
function Invoke-GitHubAPI {
    param(
        [string]$Uri,
        [string]$Method = "GET",
        [hashtable]$Body = $null
    )
    
    try {
        $headers = @{
            "Authorization" = "token $GitHubToken"
            "Accept" = "application/vnd.github.v3+json"
            "User-Agent" = "PowerShell-Migration-Check-Script"
        }
        
        $params = @{
            Uri = $Uri
            Method = $Method
            Headers = $headers
        }
        
        if ($Body) {
            $params.Body = ($Body | ConvertTo-Json -Depth 10)
        }
        
        return Invoke-RestMethod @params
    }
    catch {
        if ($_.Exception.Response.StatusCode -eq 404) {
            # Return null for 404 errors (repository not found)
            return $null
        }
        Write-Log "GitHub API call failed: $Uri - $($_.Exception.Message)" -Level "ERROR"
        throw
    }
}

# Function to get all Bitbucket projects
function Get-BitbucketProjects {
    Write-Log "Fetching all Bitbucket projects..."
    
    $projects = @()
    $start = 0
    $limit = 25
    $maxIterations = 100
    $iteration = 0
    
    do {
        $iteration++
        if ($iteration -gt $maxIterations) {
            Write-Log "Maximum iterations reached for projects. Breaking loop." -Level "WARNING"
            break
        }
        
        try {
            $uri = "$BitbucketUrl/rest/api/1.0/projects?start=$start&limit=$limit"
            Write-Log "Fetching projects from: $uri"
            $response = Invoke-BitbucketAPI -Uri $uri
            
            if ($response.values -and $response.values.Count -gt 0) {
                $projects += $response.values
                Write-Log "Retrieved $($response.values.Count) projects (Total so far: $($projects.Count))"
                
                # List the project keys for debugging
                foreach ($project in $response.values) {
                    Write-Log "  - Found project: $($project.key) - $($project.name)"
                }
            } else {
                Write-Log "No projects returned in this batch"
            }
            
            $start += $limit
            
            # Check if this is the last page
            if ($response.isLastPage) {
                Write-Log "Reached last page of projects" -Level "INFO"
                break
            }
            
        }
        catch {
            Write-Log "Failed to fetch projects from Bitbucket: $($_.Exception.Message)" -Level "ERROR"
            $Script:ErrorCount++
            return @()
        }
    } while ($true)
    
    Write-Log "Found $($projects.Count) total projects in Bitbucket" -Level "SUCCESS"
    return $projects
}

# Function to get all repositories from a Bitbucket project
function Get-BitbucketRepositories {
    param([string]$ProjectKey)
    
    Write-Log "Fetching repositories from Bitbucket project: $ProjectKey"
    
    $repositories = @()
    $start = 0
    $limit = 25
    $maxIterations = 100
    $iteration = 0
    
    do {
        $iteration++
        if ($iteration -gt $maxIterations) {
            Write-Log "Maximum iterations reached for project $ProjectKey repositories. Breaking loop." -Level "WARNING"
            break
        }
        
        try {
            $uri = "$BitbucketUrl/rest/api/1.0/projects/$ProjectKey/repos?start=$start&limit=$limit"
            $response = Invoke-BitbucketAPI -Uri $uri
            
            if ($response.values -and $response.values.Count -gt 0) {
                $repositories += $response.values
                Write-Log "Retrieved $($response.values.Count) repositories from $ProjectKey (Total so far: $($repositories.Count))"
            }
            
            $start += $limit
            
            # Check if this is the last page
            if ($response.isLastPage) {
                break
            }
            
        }
        catch {
            Write-Log "Failed to fetch repositories from project $ProjectKey $($_.Exception.Message)" -Level "ERROR"
            $Script:ErrorCount++
            return @()
        }
    } while ($true)
    
    Write-Log "Found $($repositories.Count) repositories in project $ProjectKey"
    return $repositories
}

# Function to check if a repository exists in GitHub
function Test-GitHubRepository {
    param(
        [string]$RepositoryName
    )
    
    try {
        $uri = "https://api.github.com/repos/$GitHubOrganization/$RepositoryName"
        $result = Invoke-GitHubAPI -Uri $uri -Method "GET"
        
        if ($result) {
            Write-Log "Repository '$RepositoryName' exists in GitHub" -Level "INFO"
            return $true
        } else {
            Write-Log "Repository '$RepositoryName' does not exist in GitHub" -Level "WARNING"
            return $false
        }
    }
    catch {
        Write-Log "Repository '$RepositoryName' does not exist in GitHub" -Level "WARNING"
        return $false
    }
}

# Function to generate the expected GitHub repository name
function Get-ExpectedGitHubRepositoryName {
    param(
        [string]$ProjectKey,
        [string]$RepositoryName
    )
    
    return "$ProjectKey-$RepositoryName"
}

# Function to process a single project
function Test-ProjectRepositories {
    param(
        [object]$Project
    )
    
    Write-Log "Processing project: $($Project.key) - $($Project.name)" -Level "SUCCESS"
    $Script:TotalProjects++
    
    # Get all repositories for this project
    $repositories = Get-BitbucketRepositories -ProjectKey $Project.key
    $Script:TotalRepositories += $repositories.Count
    
    $projectUnmigratedRepos = @()
    
    foreach ($repo in $repositories) {
        Write-Log "Checking repository: $($repo.name) in project $($Project.key)"
        
        # Generate expected GitHub repository name
        $expectedGitHubName = Get-ExpectedGitHubRepositoryName -ProjectKey $Project.key -RepositoryName $repo.name
        
        # Check if repository exists in GitHub
        $existsInGitHub = Test-GitHubRepository -RepositoryName $expectedGitHubName
        
        if (-not $existsInGitHub) {
            $Script:UnmigratedRepositories++
            
            $unmigratedRepo = [PSCustomObject]@{
                ProjectKey = $Project.key
                ProjectName = $Project.name
                RepositoryName = $repo.name
                RepositoryDescription = $repo.description
                ExpectedGitHubName = $expectedGitHubName
                BitbucketUrl = $repo.links.self[0].href
                CreatedDate = $repo.project.createdOn
                UpdatedDate = $repo.updatedOn
            }
            
            $projectUnmigratedRepos += $unmigratedRepo
            $Script:UnmigratedReposList += $unmigratedRepo
            
            Write-Log "UNMIGRATED: $($Project.key)/$($repo.name) -> Expected GitHub name: $expectedGitHubName" -Level "WARNING"
        } else {
            $Script:MigratedRepositories++
            
            $migratedRepo = [PSCustomObject]@{
                RepositoryName = $expectedGitHubName
            }
            
            $Script:MigratedReposList += $migratedRepo
            
            Write-Log "MIGRATED: $($Project.key)/$($repo.name) -> GitHub name: $expectedGitHubName" -Level "SUCCESS"
        }
    }
    
    if ($projectUnmigratedRepos.Count -gt 0) {
        Write-Log "Project $($Project.key) has $($projectUnmigratedRepos.Count) unmigrated repositories" -Level "WARNING"
    } else {
        Write-Log "Project $($Project.key) - All repositories have been migrated" -Level "SUCCESS"
    }
    
    return $projectUnmigratedRepos
}

# Function to export results to CSV
function Export-Results {
    param([array]$UnmigratedRepositories)
    
    if ($UnmigratedRepositories.Count -gt 0) {
        Write-Log "Exporting $($UnmigratedRepositories.Count) unmigrated repositories to: $OutputFile"
        $UnmigratedRepositories | Export-Csv -Path $OutputFile -NoTypeInformation -Encoding UTF8
        Write-Log "Results exported to: $OutputFile" -Level "SUCCESS"
    } else {
        Write-Log "No unmigrated repositories found - no CSV file created" -Level "INFO"
    }
}

# Function to export migrated repositories to CSV
function Export-MigratedResults {
    param([array]$MigratedRepositories)
    
    if ($MigratedRepositories.Count -gt 0) {
        Write-Log "Exporting $($MigratedRepositories.Count) migrated repositories to: $MigratedOutputFile"
        $MigratedRepositories | Export-Csv -Path $MigratedOutputFile -NoTypeInformation -Encoding UTF8
        Write-Log "Migrated repositories exported to: $MigratedOutputFile" -Level "SUCCESS"
    } else {
        Write-Log "No migrated repositories found - no migrated CSV file created" -Level "INFO"
    }
}

# Function to display summary report
function Show-Summary {
    Write-Log "=" * 80 -Level "INFO"
    Write-Log "MIGRATION STATUS SUMMARY" -Level "SUCCESS"
    Write-Log "=" * 80 -Level "INFO"
    Write-Log "Total Projects Checked: $Script:TotalProjects" -Level "INFO"
    Write-Log "Total Repositories Found: $Script:TotalRepositories" -Level "INFO"
    Write-Log "Migrated Repositories: $Script:MigratedRepositories" -Level "SUCCESS"
    Write-Log "Unmigrated Repositories: $Script:UnmigratedRepositories" -Level "WARNING"
    Write-Log "Errors Encountered: $Script:ErrorCount" -Level $(if ($Script:ErrorCount -gt 0) { "ERROR" } else { "INFO" })
    
    if ($Script:UnmigratedRepositories -gt 0) {
        Write-Log "=" * 80 -Level "INFO"
        Write-Log "UNMIGRATED REPOSITORIES BY PROJECT:" -Level "WARNING"
        Write-Log "=" * 80 -Level "INFO"
        
        $groupedByProject = $Script:UnmigratedReposList | Group-Object -Property ProjectKey
        foreach ($group in $groupedByProject) {
            Write-Log "Project: $($group.Name) ($($group.Count) unmigrated repositories)" -Level "WARNING"
            foreach ($repo in $group.Group) {
                Write-Log "  - $($repo.RepositoryName) -> Expected: $($repo.ExpectedGitHubName)" -Level "INFO"
            }
        }
    }
    
    Write-Log "=" * 80 -Level "INFO"
    
    $migrationPercentage = if ($Script:TotalRepositories -gt 0) { 
        [math]::Round((($Script:TotalRepositories - $Script:UnmigratedRepositories) / $Script:TotalRepositories) * 100, 2) 
    } else { 
        0 
    }
    Write-Log "Migration Completion Rate: $migrationPercentage%" -Level "SUCCESS"
}

# Main execution function
function Start-UnmigratedCheck {
    Write-Log "Starting unmigrated repositories check" -Level "SUCCESS"
    Write-Log "Bitbucket URL: $BitbucketUrl"
    Write-Log "GitHub Organization: $GitHubOrganization"
    Write-Log "Output File: $OutputFile"
    Write-Log "Migrated Output File: $MigratedOutputFile"
    Write-Log "Log File: $LogFile"
    
    # Parse project filter if provided
    $projectsToCheck = @()
    if ($ProjectFilter -and $ProjectFilter.Trim() -ne "") {
        $projectsToCheck = $ProjectFilter.Split(',') | ForEach-Object { $_.Trim().ToUpper() }
        Write-Log "Project filter applied: $($projectsToCheck -join ', ')" -Level "INFO"
    }
    
    # Get all projects from Bitbucket
    $allProjects = Get-BitbucketProjects
    if ($allProjects.Count -eq 0) {
        Write-Log "No projects found in Bitbucket. Exiting." -Level "ERROR"
        return
    }
    
    # Filter projects if filter is specified
    $projectsToProcess = if ($projectsToCheck.Count -gt 0) {
        $allProjects | Where-Object { $projectsToCheck -contains $_.key.ToUpper() }
    } else {
        $allProjects
    }
    
    # Filter out projects containing "archive" in their name (case-insensitive)
    $projectsBeforeArchiveFilter = $projectsToProcess.Count
    $projectsToProcess = $projectsToProcess | Where-Object { $_.name -notmatch "archive" }
    $archivedProjectsFiltered = $projectsBeforeArchiveFilter - $projectsToProcess.Count
    
    if ($archivedProjectsFiltered -gt 0) {
        Write-Log "Filtered out $archivedProjectsFiltered projects containing 'archive' in their name" -Level "INFO"
    }
    
    if ($projectsToProcess.Count -eq 0) {
        Write-Log "No projects match the specified filter. Exiting." -Level "ERROR"
        return
    }
    
    Write-Log "Processing $($projectsToProcess.Count) projects..."
    
    # Process each project
    foreach ($project in $projectsToProcess) {
        try {
            Test-ProjectRepositories -Project $project
        }
        catch {
            Write-Log "Failed to process project '$($project.key)': $($_.Exception.Message)" -Level "ERROR"
            $Script:ErrorCount++
        }
    }
    
    # Export results and show summary
    Export-Results -UnmigratedRepositories $Script:UnmigratedReposList
    Export-MigratedResults -MigratedRepositories $Script:MigratedReposList
    Show-Summary
}

# Script entry point
try {
    # Initialize log file
    if (Test-Path $LogFile) {
        Remove-Item $LogFile -Force
    }
    
    Start-UnmigratedCheck
}
catch {
    Write-Log "Fatal error occurred: $($_.Exception.Message)" -Level "ERROR"
    exit 1
}

Write-Log "Script execution completed. Check the log file for details: $LogFile"
Write-Log "Unmigrated repositories exported to: $OutputFile"
Write-Log "Migrated repositories exported to: $MigratedOutputFile"
