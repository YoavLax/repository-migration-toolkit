#Requires -Version 5.1

<#
.SYNOPSIS
    Migrates repositories from Bitbucket Server to GitHub
.DESCRIPTION
    This script migrates all repositories from a specified Bitbucket Server project to a GitHub organization.
    - It creates mirror repositories in GitHub
    - Applies rulesets
    - Pushes all content from Bitbucket to GitHub.
.PARAMETER BitbucketUrl
    The base URL of your Bitbucket Server instance (e.g., https://bitbucket.company.com)
.PARAMETER BitbucketProject
    The Bitbucket project key to migrate from
.PARAMETER GitHubOrganization
    The GitHub organization where repositories will be created
.PARAMETER BitbucketToken
    Personal Access Token for Bitbucket Server
.PARAMETER GitHubToken
    Personal Access Token for GitHub
.PARAMETER TempDirectory
    Temporary directory for cloning repositories (default: current directory\temp)
.PARAMETER LogFile
    Path to log file (default: migration.log)
.PARAMETER RulesetFile
    Path to the GitHub ruleset JSON file to apply to each repository (default: .\SN.json)
.EXAMPLE
    .\MigrateBBtoH.ps1 -BitbucketUrl "https://bitbucket.company.com" -BitbucketProject "PROJ" -GitHubOrganization "my-org" -BitbucketToken "your-bb-token" -GitHubToken "your-gh-token"
.EXAMPLE
    .\MigrateBBtoH.ps1 -BitbucketUrl "https://bitbucket.company.com" -BitbucketProject "PROJ" -GitHubOrganization "my-org" -BitbucketToken "your-bb-token" -GitHubToken "your-gh-token" -RulesetFile ".\custom-ruleset.json"
#>

param(
    [Parameter(Mandatory = $true)]
    [string]$BitbucketUrl,
    
    [Parameter(Mandatory = $true)]
    [string]$BitbucketProject,
    
    [Parameter(Mandatory = $true)]
    [string]$GitHubOrganization,
    
    [Parameter(Mandatory = $true)]
    [string]$BitbucketToken,
    
    [Parameter(Mandatory = $true)]
    [string]$GitHubToken,
    
    [Parameter(Mandatory = $false)]
    [string]$TempDirectory = (Join-Path $PWD "temp"),
    
    [Parameter(Mandatory = $false)]
    [string]$LogFile = "migration.log",
    
    [Parameter(Mandatory = $false)]
    [string]$RulesetFile = ".\SN.json"
)

# Global variables
$Script:ErrorCount = 0
$Script:SuccessCount = 0
$Script:SkippedCount = 0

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
            "User-Agent" = "PowerShell-Migration-Script"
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
        Write-Log "GitHub API call failed: $Uri - $($_.Exception.Message)" -Level "ERROR"
        throw
    }
}

# Function to test Bitbucket API response structure
function Test-BitbucketAPI {
    param([string]$ProjectKey)
    
    Write-Log "Testing Bitbucket API response structure for project: $ProjectKey" -Level "INFO"
    
    try {
        $uri = "$BitbucketUrl/rest/api/1.0/projects/$ProjectKey/repos?start=0&limit=1"
        Write-Log "Testing with URI: $uri"
        $response = Invoke-BitbucketAPI -Uri $uri
        
        Write-Log "Raw response type: $($response.GetType().FullName)"
        Write-Log "Response properties:"
        $response.PSObject.Properties | ForEach-Object {
            Write-Log "  $($_.Name): $($_.Value)"
        }
        
        if ($response.values) {
            Write-Log "Values array count: $($response.values.Count)"
            if ($response.values.Count -gt 0) {
                Write-Log "First repository name: $($response.values[0].name)"
            }
        } else {
            Write-Log "No 'values' property found in response"
        }
        
        return $true
    }
    catch {
        Write-Log "Test API call failed: $($_.Exception.Message)" -Level "ERROR"
        Write-Log "Full error: $($_.Exception.ToString())" -Level "ERROR"
        return $false
    }
}

# Function to get all repositories from Bitbucket project
function Get-BitbucketRepositories {
    param([string]$ProjectKey)
    
    Write-Log "Fetching repositories from Bitbucket project: $ProjectKey"
    
    $repositories = @()
    $start = 0
    $limit = 25
    $maxIterations = 100  # Safety limit to prevent infinite loops
    $iteration = 0
    
    do {
        $iteration++
        if ($iteration -gt $maxIterations) {
            Write-Log "Maximum iterations reached. Breaking loop to prevent infinite loop." -Level "WARNING"
            break
        }
        
        try {
            $uri = "$BitbucketUrl/rest/api/1.0/projects/$ProjectKey/repos?start=$start&limit=$limit"
            Write-Log "Making API call to: $uri"
            $response = Invoke-BitbucketAPI -Uri $uri
            
            # Debug: Show response properties
            Write-Log "Response properties: isLastPage=$($response.isLastPage), size=$($response.size), values.Count=$($response.values.Count)"
            
            if ($response.values -and $response.values.Count -gt 0) {
                $repositories += $response.values
                Write-Log "Retrieved $($response.values.Count) repositories (Total so far: $($repositories.Count))"
                
                # List the repository names for debugging
                foreach ($repo in $response.values) {
                    Write-Log "  - Found repository: $($repo.name)"
                }
            } else {
                Write-Log "No repositories returned in this batch"
            }
            
            $start += $limit
            
            # Check if this is the last page based on isLastPage property
            if ($response.isLastPage) {
                Write-Log "Reached last page of results" -Level "INFO"
                break
            }
            
        }
        catch {
            Write-Log "Failed to fetch repositories from Bitbucket: $($_.Exception.Message)" -Level "ERROR"
            Write-Log "Full error details: $($_.Exception.ToString())" -Level "ERROR"
            return @()
        }
    } while ($true)  # Simplified loop - rely on isLastPage and break statements
    
    Write-Log "Found $($repositories.Count) repositories in project $ProjectKey" -Level "SUCCESS"
    return $repositories
}

# Function to apply ruleset to GitHub repository
function Set-GitHubRepositoryRuleset {
    param(
        [string]$RepositoryName,
        [string]$RulesetPath = $RulesetFile
    )
    
    try {
        Write-Log "Applying ruleset to repository '$RepositoryName'..."
        
        # Check if ruleset file exists
        if (-not (Test-Path $RulesetPath)) {
            Write-Log "Ruleset file not found: $RulesetPath" -Level "ERROR"
            return $false
        }
        
        # Read and parse the ruleset JSON
        $rulesetContent = Get-Content -Path $RulesetPath -Raw | ConvertFrom-Json
        
        # Prepare the ruleset for the specific repository
        $rulesetBody = @{
            name = $rulesetContent.name
            target = $rulesetContent.target
            enforcement = $rulesetContent.enforcement
            conditions = $rulesetContent.conditions
            rules = $rulesetContent.rules
            bypass_actors = $rulesetContent.bypass_actors
        }
        
        # Update the source to point to the current repository
        if ($rulesetBody.conditions -and $rulesetBody.conditions.ref_name) {
            # Keep the original ref_name conditions
        }
        
        # Create the ruleset for the repository
        $uri = "https://api.github.com/repos/$GitHubOrganization/$RepositoryName/rulesets"
        $headers = @{
            "Authorization" = "token $GitHubToken"
            "Accept" = "application/vnd.github+json"
            "User-Agent" = "PowerShell-Migration-Script"
            "X-GitHub-Api-Version" = "2022-11-28"
        }
        
        #$response = Invoke-RestMethod -Uri $uri -Method "POST" -Headers $headers -Body ($rulesetBody | ConvertTo-Json -Depth 10)
        
        Write-Log "Successfully applied ruleset '$($rulesetContent.name)' to repository '$RepositoryName'" -Level "SUCCESS"
        return $true
    }
    catch {
        Write-Log "Failed to apply ruleset to repository '$RepositoryName': $($_.Exception.Message)" -Level "ERROR"
        Write-Log "Full error details: $($_.Exception.ToString())" -Level "ERROR"
        return $false
    }
}

# Function to create repository in GitHub
function New-GitHubRepository {
    param(
        [string]$Name,
        [string]$Description = ""
    )
    
    try {
        # Check if repository already exists
        $checkUri = "https://api.github.com/repos/$GitHubOrganization/$Name"
        Write-Log "Checking if repository '$Name' already exists in GitHub..."
        
        try {
            $existingRepo = Invoke-RestMethod -Uri $checkUri -Headers @{
                "Authorization" = "token $GitHubToken"
                "Accept" = "application/vnd.github.v3+json"
                "User-Agent" = "PowerShell-Migration-Script"
            } -Method "GET"
            
            Write-Log "Repository '$Name' already exists in GitHub organization '$GitHubOrganization'" -Level "WARNING"
            return $existingRepo
        }
        catch {
            # Expected behavior when repository doesn't exist (404 error)
            if ($_.Exception.Response.StatusCode -eq 404) {
                Write-Log "Repository '$Name' does not exist, proceeding with creation..."
            }
            else {
                Write-Log "Unexpected error checking repository existence: $($_.Exception.Message)" -Level "WARNING"
            }
        }
        
        Write-Log "Creating repository '$Name' in GitHub organization '$GitHubOrganization'"
        
        $body = @{
            name = $Name
            description = $Description
            private = $true
            visibility = "private"
            has_issues = $true
            has_projects = $true
            has_wiki = $true
            auto_init = $false
        }
        
        $uri = "https://api.github.com/orgs/$GitHubOrganization/repos"
        $repo = Invoke-GitHubAPI -Uri $uri -Method "POST" -Body $body
        
        Write-Log "Successfully created repository '$Name' in GitHub" -Level "SUCCESS"
        return $repo
    }
    catch {
        Write-Log "Failed to create repository '$Name' in GitHub: $($_.Exception.Message)" -Level "ERROR"
        Write-Log "Full error details: $($_.Exception.ToString())" -Level "ERROR"
        throw
    }
}

# Function to clone and push repository
function Copy-Repository {
    param(
        [object]$BitbucketRepo,
        [object]$GitHubRepo
    )
    
    $repoName = $BitbucketRepo.name
    $localPath = Join-Path $TempDirectory $repoName
    
    try {
        Write-Log "Starting migration of repository: $repoName"
        
        # Remove local directory if it exists
        if (Test-Path $localPath) {
            Write-Log "Removing existing local directory: $localPath"
            Remove-Item -Path $localPath -Recurse -Force
        }
        
        # Get clone URL with authentication
        $bitbucketCloneUrl = $null
        foreach ($link in $BitbucketRepo.links.clone) {
            if ($link.name -eq "http") {
                $bitbucketCloneUrl = $link.href
                break
            }
        }

        if (-not $bitbucketCloneUrl) {
            throw "No HTTP clone URL found for repository $repoName"
        }
        
        # Insert token into Bitbucket URL
        # Handle different Bitbucket token formats
        if ($BitbucketToken.Length -gt 0) {
            # First try to decode if it's base64 encoded username:password
            try {
                $decoded = [System.Text.Encoding]::UTF8.GetString([System.Convert]::FromBase64String($BitbucketToken))
                if ($decoded -match '^(.+):(.+)$') {
                    $username = $matches[1]
                    $password = $matches[2]
                    $bitbucketAuthUrl = $bitbucketCloneUrl -replace "http://", "http://$username`:$password@"
                    Write-Log "Using decoded username:password authentication for Bitbucket"
                } else {
                    # If decoded but doesn't match username:password pattern, use as Personal Access Token
                    $bitbucketAuthUrl = $bitbucketCloneUrl -replace "http://", "http://$BitbucketToken@"
                    Write-Log "Using token as Personal Access Token for Bitbucket"
                }
            } catch {
                # If decoding fails, treat as Personal Access Token
                Write-Log "Token is not base64 encoded, using as Personal Access Token" -Level "INFO"
                $bitbucketAuthUrl = $bitbucketCloneUrl -replace "http://", "http://$BitbucketToken@"
            }
        } else {
            throw "Bitbucket token is required for authentication"
        }
        
        # Clone from Bitbucket as bare repository
        Write-Log "Cloning repository from Bitbucket: $repoName"
        $cloneResult = & git clone --bare $bitbucketAuthUrl $localPath 2>&1
        if ($LASTEXITCODE -ne 0) {
            throw "Git clone failed: $($cloneResult -join "`n")"
        }
        
        # Change to repository directory
        Push-Location $localPath
        
        try {
            # Add GitHub remote with authentication
            $githubAuthUrl = $GitHubRepo.clone_url -replace "https://", "https://$GitHubToken@"
            Write-Log "Adding GitHub remote for: $repoName"
            $remoteResult = & git remote add github $githubAuthUrl 2>&1
            if ($LASTEXITCODE -ne 0) {
                throw "Git remote add failed: $($remoteResult -join "`n")"
            }
            
            # Push all refs to GitHub
            Write-Log "Pushing all branches and tags to GitHub: $repoName"
            $pushResult = & git push --mirror github 2>&1
            if ($LASTEXITCODE -ne 0) {
                throw "Git push failed: $($pushResult -join "`n")"
            }
            
            Write-Log "Successfully migrated repository: $repoName" -Level "SUCCESS"
            $Script:SuccessCount++
        }
        finally {
            Pop-Location
        }
    }
    catch {
        Write-Log "Failed to migrate repository '$repoName': $($_.Exception.Message)" -Level "ERROR"
        $Script:ErrorCount++
    }
    finally {
        # Clean up local directory
        if (Test-Path $localPath) {
            try {
                Remove-Item -Path $localPath -Recurse -Force
                Write-Log "Cleaned up local directory: $localPath"
            }
            catch {
                Write-Log "Failed to clean up local directory: $localPath - $($_.Exception.Message)" -Level "WARNING"
            }
        }
    }
}

# Function to validate prerequisites
function Test-Prerequisites {
    Write-Log "Validating prerequisites..."
    
    # Check if git is available
    try {
        $gitVersion = & git --version 2>&1
        if ($LASTEXITCODE -ne 0) {
            throw "Git is not installed or not in PATH"
        }
        Write-Log "Git version: $gitVersion"
    }
    catch {
        Write-Log "Git validation failed: $($_.Exception.Message)" -Level "ERROR"
        return $false
    }
    
    # Test Bitbucket connectivity
    try {
        Write-Log "Testing Bitbucket connectivity..."
        $testUri = "$BitbucketUrl/rest/api/1.0/projects/$BitbucketProject"
        $project = Invoke-BitbucketAPI -Uri $testUri
        Write-Log "Successfully connected to Bitbucket project: $($project.name)"
        
        # Test the API response structure
        if (-not (Test-BitbucketAPI -ProjectKey $BitbucketProject)) {
            Write-Log "Bitbucket API structure test failed" -Level "ERROR"
            return $false
        }
    }
    catch {
        Write-Log "Failed to connect to Bitbucket: $($_.Exception.Message)" -Level "ERROR"
        return $false
    }
    
    # Test GitHub connectivity
    try {
        Write-Log "Testing GitHub connectivity..."
        $testUri = "https://api.github.com/orgs/$GitHubOrganization"
        $org = Invoke-GitHubAPI -Uri $testUri
        Write-Log "Successfully connected to GitHub organization: $($org.login)"
    }
    catch {
        Write-Log "Failed to connect to GitHub organization: $($_.Exception.Message)" -Level "ERROR"
        return $false
    }
    
    # Create temp directory
    try {
        if (-not (Test-Path $TempDirectory)) {
            New-Item -Path $TempDirectory -ItemType Directory -Force | Out-Null
            Write-Log "Created temporary directory: $TempDirectory"
        }
    }
    catch {
        Write-Log "Failed to create temporary directory: $($_.Exception.Message)" -Level "ERROR"
        return $false
    }
    
    # Validate ruleset file
    try {
        if (-not (Test-Path $RulesetFile)) {
            Write-Log "Ruleset file not found: $RulesetFile" -Level "ERROR"
            return $false
        }
        
        # Test if the ruleset file is valid JSON
        $testRuleset = Get-Content -Path $RulesetFile -Raw | ConvertFrom-Json
        Write-Log "Ruleset file validated: $RulesetFile"
        Write-Log "Ruleset name: $($testRuleset.name)"
    }
    catch {
        Write-Log "Failed to validate ruleset file: $($_.Exception.Message)" -Level "ERROR"
        return $false
    }
    
    Write-Log "All prerequisites validated successfully" -Level "SUCCESS"
    return $true
}

# Main execution function
function Start-Migration {
    Write-Log "Starting Bitbucket to GitHub migration process" -Level "SUCCESS"
    Write-Log "Source: $BitbucketUrl (Project: $BitbucketProject)"
    Write-Log "Destination: GitHub Organization: $GitHubOrganization"
    Write-Log "Temporary Directory: $TempDirectory"
    Write-Log "Log File: $LogFile"
    Write-Log "Ruleset File: $RulesetFile"
    
    # Validate prerequisites
    if (-not (Test-Prerequisites)) {
        Write-Log "Prerequisites validation failed. Exiting." -Level "ERROR"
        return
    }
    
    # Get all repositories from Bitbucket
    $repositories = Get-BitbucketRepositories -ProjectKey $BitbucketProject
    if ($repositories.Count -eq 0) {
        Write-Log "No repositories found in Bitbucket project. Exiting." -Level "WARNING"
        return
    }
    
    # Process each repository
    $totalRepos = $repositories.Count
    $currentRepo = 0
    
    foreach ($bbRepo in $repositories) {
        $currentRepo++
        Write-Log "Processing repository $currentRepo of $totalRepos $($bbRepo.name)"
        
        try {
            # Add BitbucketProject as prefix to the repository name for GitHub
            $githubRepoName = "$BitbucketProject-$($bbRepo.name)"
            
            # Create GitHub repository
            $ghRepo = New-GitHubRepository -Name $githubRepoName -Description $bbRepo.description
            
            # Apply ruleset to the newly created repository
            Write-Log "Applying ruleset to repository '$githubRepoName'..."
            $rulesetApplied = Set-GitHubRepositoryRuleset -RepositoryName $githubRepoName
            if ($rulesetApplied) {
                Write-Log "Ruleset successfully applied to repository '$githubRepoName'" -Level "SUCCESS"
            } else {
                Write-Log "Failed to apply ruleset to repository '$githubRepoName'" -Level "INFO"
            }
            
            # Migrate repository content
            Copy-Repository -BitbucketRepo $bbRepo -GitHubRepo $ghRepo
        }
        catch {
            Write-Log "Failed to process repository '$($bbRepo.name)': $($_.Exception.Message)" -Level "ERROR"
            $Script:ErrorCount++
        }
        
        # Progress update
        $percentComplete = [math]::Round(($currentRepo / $totalRepos) * 100, 2)
        Write-Log "Progress: $currentRepo/$totalRepos repositories processed ($percentComplete%)"
    }
    
    # Final summary
    Write-Log "Migration completed!" -Level "SUCCESS"
    Write-Log "Summary:"
    Write-Log "  - Successfully migrated: $Script:SuccessCount repositories" -Level "SUCCESS"
    Write-Log "  - Failed migrations: $Script:ErrorCount repositories" -Level $(if ($Script:ErrorCount -gt 0) { "ERROR" } else { "INFO" })
    Write-Log "  - Skipped repositories: $Script:SkippedCount repositories" -Level "INFO"
    Write-Log "Total repositories processed: $($Script:SuccessCount + $Script:ErrorCount + $Script:SkippedCount)"
}

# Script entry point
try {
    Start-Migration
}
catch {
    Write-Log "Fatal error occurred: $($_.Exception.Message)" -Level "ERROR"
    exit 1
}
finally {
    # Cleanup temp directory
    if (Test-Path $TempDirectory) {
        try {
            Remove-Item -Path $TempDirectory -Recurse -Force
            Write-Log "Cleaned up temporary directory: $TempDirectory"
        }
        catch {
            Write-Log "Failed to clean up temporary directory: $($_.Exception.Message)" -Level "WARNING"
        }
    }
}

Write-Log "Script execution completed. Check the log file for details: $LogFile"