#Requires -Version 5.1

<#
.SYNOPSIS
    Lists all repositories from all projects in Bitbucket Server and exports to CSV
.DESCRIPTION
    This script connects to a Bitbucket Server instance, retrieves all projects, then fetches all repositories 
    from each project and exports the information to a CSV file named allrepos.csv.
.PARAMETER BitbucketUrl
    The base URL of your Bitbucket Server instance (e.g., https://bitbucket.company.com)
.PARAMETER BitbucketToken
    Personal Access Token for Bitbucket Server (base64 encoded username:password)
.PARAMETER OutputFile
    Path to the CSV file where repository information will be exported (default: allrepos.csv)
.PARAMETER LogFile
    Path to log file (default: list-all-repos.log)
.EXAMPLE
    .\ListAllReposFromAllProjects.ps1
.EXAMPLE
    .\ListAllReposFromAllProjects.ps1 -BitbucketUrl "https://bitbucket.company.com" -BitbucketToken "your-token" -OutputFile "custom-repos.csv"
#>

param(
    [Parameter(Mandatory = $true)]
    [string]$BitbucketUrl,
    
    [Parameter(Mandatory = $true)]
    [string]$BitbucketToken,
    
    [Parameter(Mandatory = $false)]
    [string]$OutputFile = "allrepos.csv",
    
    [Parameter(Mandatory = $false)]
    [string]$LogFile = "list-all-repos.log"
)

# Global variables for tracking
$Script:TotalProjects = 0
$Script:TotalRepositories = 0
$Script:ErrorCount = 0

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

# Function to get all projects from Bitbucket
function Get-BitbucketProjects {
    Write-Log "Fetching all projects from Bitbucket..." -Level "INFO"
    
    $projects = @()
    $start = 0
    $limit = 25
    $maxIterations = 100  # Safety limit to prevent infinite loops
    $iteration = 0
    
    do {
        $iteration++
        if ($iteration -gt $maxIterations) {
            Write-Log "Maximum iterations reached while fetching projects. Breaking loop to prevent infinite loop." -Level "WARNING"
            break
        }
        
        try {
            $uri = "$BitbucketUrl/rest/api/1.0/projects?start=$start&limit=$limit"
            Write-Log "Making API call to: $uri" -Level "INFO"
            $response = Invoke-BitbucketAPI -Uri $uri
            
            # Debug: Show response properties
            Write-Log "Projects response: isLastPage=$($response.isLastPage), size=$($response.size), values.Count=$($response.values.Count)" -Level "INFO"
            
            if ($response.values -and $response.values.Count -gt 0) {
                $projects += $response.values
                Write-Log "Retrieved $($response.values.Count) projects (Total so far: $($projects.Count))" -Level "INFO"
                
                # List the project keys for debugging
                foreach ($project in $response.values) {
                    Write-Log "  - Found project: $($project.key) - $($project.name)" -Level "INFO"
                }
            } else {
                Write-Log "No projects returned in this batch" -Level "WARNING"
            }
            
            $start += $limit
            
            # Check if this is the last page based on isLastPage property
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
    
    $Script:TotalProjects = $projects.Count
    Write-Log "Found $($projects.Count) projects in Bitbucket" -Level "SUCCESS"
    return $projects
}

# Function to get all repositories from a Bitbucket project
function Get-BitbucketRepositories {
    param([string]$ProjectKey)
    
    Write-Log "Fetching repositories from Bitbucket project: $ProjectKey" -Level "INFO"
    
    $repositories = @()
    $start = 0
    $limit = 25
    $maxIterations = 100  # Safety limit to prevent infinite loops
    $iteration = 0
    
    do {
        $iteration++
        if ($iteration -gt $maxIterations) {
            Write-Log "Maximum iterations reached for project $ProjectKey. Breaking loop to prevent infinite loop." -Level "WARNING"
            break
        }
        
        try {
            $uri = "$BitbucketUrl/rest/api/1.0/projects/$ProjectKey/repos?start=$start&limit=$limit"
            Write-Log "Making API call to: $uri" -Level "INFO"
            $response = Invoke-BitbucketAPI -Uri $uri
            
            # Debug: Show response properties
            Write-Log "Repositories response for $ProjectKey`: isLastPage=$($response.isLastPage), size=$($response.size), values.Count=$($response.values.Count)" -Level "INFO"
            
            if ($response.values -and $response.values.Count -gt 0) {
                $repositories += $response.values
                Write-Log "Retrieved $($response.values.Count) repositories from project $ProjectKey (Total so far: $($repositories.Count))" -Level "INFO"
            } else {
                Write-Log "No repositories returned in this batch for project $ProjectKey" -Level "INFO"
            }
            
            $start += $limit
            
            # Check if this is the last page based on isLastPage property
            if ($response.isLastPage) {
                Write-Log "Reached last page of results for project $ProjectKey" -Level "INFO"
                break
            }
            
        }
        catch {
            Write-Log "Failed to fetch repositories from Bitbucket project $ProjectKey`: $($_.Exception.Message)" -Level "ERROR"
            $Script:ErrorCount++
            return @()
        }
    } while ($true)
    
    Write-Log "Found $($repositories.Count) repositories in project $ProjectKey" -Level "SUCCESS"
    return $repositories
}

# Function to convert repository data to CSV format (PROJECT-REPONAME format)
function Convert-RepositoriesToCsvData {
    param(
        [array]$Repositories,
        [string]$ProjectKey,
        [string]$ProjectName
    )
    
    $csvData = @()
    
    foreach ($repo in $Repositories) {
        $repositoryName = "$ProjectKey-$($repo.name)"
        
        $repoData = [PSCustomObject]@{
            RepositoryName = $repositoryName
        }
        
        $csvData += $repoData
    }
    
    return $csvData
}

# Main script execution
function Main {
    Write-Log "Starting Bitbucket repository listing process..." -Level "INFO"
    Write-Log "Bitbucket URL: $BitbucketUrl" -Level "INFO"
    Write-Log "Output file: $OutputFile" -Level "INFO"
    Write-Log "Log file: $LogFile" -Level "INFO"
    
    # Initialize log file
    if (Test-Path $LogFile) {
        Remove-Item $LogFile -Force
    }
    
    # Test Bitbucket connection
    try {
        Write-Log "Testing Bitbucket connection..." -Level "INFO"
        $testUri = "$BitbucketUrl/rest/api/1.0/projects?limit=1"
        $testResponse = Invoke-BitbucketAPI -Uri $testUri
        Write-Log "Bitbucket connection test successful" -Level "SUCCESS"
    }
    catch {
        Write-Log "Failed to connect to Bitbucket: $($_.Exception.Message)" -Level "ERROR"
        Write-Log "Please check your Bitbucket URL and token" -Level "ERROR"
        exit 1
    }
    
    # Get all projects
    $projects = Get-BitbucketProjects
    
    if ($projects.Count -eq 0) {
        Write-Log "No projects found in Bitbucket" -Level "WARNING"
        exit 1
    }
    
    # Initialize array to store all repository data
    $allRepositoriesData = @()
    
    # Process each project
    foreach ($project in $projects) {
        Write-Log "Processing project: $($project.key) - $($project.name)" -Level "INFO"
        
        # Get repositories for this project
        $repositories = Get-BitbucketRepositories -ProjectKey $project.key
        
        if ($repositories.Count -gt 0) {
            # Convert repository data to CSV format
            $csvData = Convert-RepositoriesToCsvData -Repositories $repositories -ProjectKey $project.key -ProjectName $project.name
            $allRepositoriesData += $csvData
            $Script:TotalRepositories += $repositories.Count
            
            Write-Log "Added $($repositories.Count) repositories from project $($project.key) to export data" -Level "SUCCESS"
        } else {
            Write-Log "No repositories found in project $($project.key)" -Level "INFO"
        }
    }
    
    # Export data to CSV
    if ($allRepositoriesData.Count -gt 0) {
        try {
            Write-Log "Exporting $($allRepositoriesData.Count) repositories to $OutputFile..." -Level "INFO"
            $allRepositoriesData | Export-Csv -Path $OutputFile -NoTypeInformation -Encoding UTF8
            Write-Log "Successfully exported repository data to $OutputFile" -Level "SUCCESS"
        }
        catch {
            Write-Log "Failed to export data to CSV: $($_.Exception.Message)" -Level "ERROR"
            $Script:ErrorCount++
        }
    } else {
        Write-Log "No repository data to export" -Level "WARNING"
    }
    
    # Print summary
    Write-Log "=== SUMMARY ===" -Level "INFO"
    Write-Log "Total projects processed: $Script:TotalProjects" -Level "INFO"
    Write-Log "Total repositories found: $Script:TotalRepositories" -Level "INFO"
    Write-Log "Total errors encountered: $Script:ErrorCount" -Level "INFO"
    Write-Log "Output file: $OutputFile" -Level "INFO"
    Write-Log "Log file: $LogFile" -Level "INFO"
    
    if ($Script:ErrorCount -eq 0) {
        Write-Log "Repository listing completed successfully!" -Level "SUCCESS"
    } else {
        Write-Log "Repository listing completed with $Script:ErrorCount errors. Check the log file for details." -Level "WARNING"
    }
}

# Execute main function
Main
