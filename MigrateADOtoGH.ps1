#Requires -Version 5.1

<#
.SYNOPSIS
    Migrates repositories from Azure DevOps to GitHub
.DESCRIPTION
    This script migrates all repositories from a specified Azure DevOps project to a GitHub organization.
    It creates mirror repositories in GitHub and pushes all content from Azure DevOps to GitHub.
.PARAMETER AzureDevOpsOrganization
    The Azure DevOps organization name (e.g., "myorg" for https://dev.azure.com/myorg)
.PARAMETER AzureDevOpsProject
    The Azure DevOps project name to migrate from
.PARAMETER GitHubOrganization
    The GitHub organization where repositories will be created
.PARAMETER RepositoryNames
    Array of specific repository names to migrate (if not specified, all repositories in the project will be migrated)
.PARAMETER AzureDevOpsToken
    Personal Access Token for Azure DevOps
.PARAMETER GitHubToken
    Personal Access Token for GitHub
.PARAMETER TempDirectory
    Temporary directory for cloning repositories (default: current directory\temp)
.PARAMETER LogFile
    Path to log file (default: migration.log)
.PARAMETER LargeFileHandling
    How to handle large files (>100MB): Skip (skip repos with large files), ConvertToLFS (convert to Git LFS), WarnAndContinue (default - warn but continue with other files)
.EXAMPLE
    .\MigrateADOtoGH.ps1 -AzureDevOpsOrganization "myorg" -AzureDevOpsProject "MyProject" -GitHubOrganization "my-org" -RepositoryNames @("repo1", "repo2", "repo3") -AzureDevOpsToken "your-ado-token" -GitHubToken "your-gh-token"
.EXAMPLE
    .\MigrateADOtoGH.ps1 -AzureDevOpsOrganization "myorg" -AzureDevOpsProject "MyProject" -GitHubOrganization "my-org" -LargeFileHandling "ConvertToLFS" -AzureDevOpsToken "your-ado-token" -GitHubToken "your-gh-token"
#>

param(
    [Parameter(Mandatory = $true)]
    [string]$AzureDevOpsOrganization,
    
    [Parameter(Mandatory = $true)]
    [string]$AzureDevOpsProject,
    
    [Parameter(Mandatory = $true)]
    [string]$GitHubOrganization,
    
    [Parameter(Mandatory = $false)]
    [string[]]$RepositoryNames = @(),
    
    [Parameter(Mandatory = $true)]
    [string]$AzureDevOpsToken,
    
    [Parameter(Mandatory = $true)]
    [string]$GitHubToken,
    
    [Parameter(Mandatory = $false)]
    [string]$TempDirectory = (Join-Path $PWD "temp"),
    
    [Parameter(Mandatory = $false)]
    [string]$LogFile = "migration.log",
    
    [Parameter(Mandatory = $false)]
    [ValidateSet("Skip", "ConvertToLFS", "WarnAndContinue")]
    [string]$LargeFileHandling = "WarnAndContinue"
)

# Load required assemblies
Add-Type -AssemblyName System.Web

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

# Function to make REST API calls to Azure DevOps
function Invoke-AzureDevOpsAPI {
    param(
        [string]$Uri,
        [string]$Method = "GET",
        [hashtable]$Body = $null
    )
    
    try {
        # Azure DevOps uses Basic authentication with PAT
        $encodedToken = [Convert]::ToBase64String([Text.Encoding]::ASCII.GetBytes(":$AzureDevOpsToken"))
        $headers = @{
            "Authorization" = "Basic $encodedToken"
            "Content-Type" = "application/json"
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
        Write-Log "Azure DevOps API call failed: $Uri - $($_.Exception.Message)" -Level "ERROR"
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

# Function to test Azure DevOps API response structure
function Test-AzureDevOpsAPI {
    param([string]$ProjectName)
    
    Write-Log "Testing Azure DevOps API response structure for project: $ProjectName" -Level "INFO"
    
    try {
        $uri = "https://dev.azure.com/$AzureDevOpsOrganization/$ProjectName/_apis/git/repositories?api-version=7.0&`$top=1"
        Write-Log "Testing with URI: $uri"
        $response = Invoke-AzureDevOpsAPI -Uri $uri
        
        Write-Log "Raw response type: $($response.GetType().FullName)"
        Write-Log "Response properties:"
        $response.PSObject.Properties | ForEach-Object {
            Write-Log "  $($_.Name): $($_.Value)"
        }
        
        if ($response.value) {
            Write-Log "Value array count: $($response.value.Count)"
            if ($response.value.Count -gt 0) {
                Write-Log "First repository name: $($response.value[0].name)"
            }
        } else {
            Write-Log "No 'value' property found in response"
        }
        
        return $true
    }
    catch {
        Write-Log "Test API call failed: $($_.Exception.Message)" -Level "ERROR"
        Write-Log "Full error: $($_.Exception.ToString())" -Level "ERROR"
        return $false
    }
}

# Function to get all repositories from Azure DevOps project
function Get-AzureDevOpsRepositories {
    param([string]$ProjectName)
    
    Write-Log "Fetching repositories from Azure DevOps project: $ProjectName"
    
    $repositories = @()
    $skip = 0
    $top = 100
    $maxIterations = 100  # Safety limit to prevent infinite loops
    $iteration = 0
    
    do {
        $iteration++
        if ($iteration -gt $maxIterations) {
            Write-Log "Maximum iterations reached. Breaking loop to prevent infinite loop." -Level "WARNING"
            break
        }
        
        try {
            $uri = "https://dev.azure.com/$AzureDevOpsOrganization/$ProjectName/_apis/git/repositories?api-version=7.0&`$skip=$skip&`$top=$top"
            Write-Log "Making API call to: $uri"
            $response = Invoke-AzureDevOpsAPI -Uri $uri
            
            # Debug: Show response properties
            Write-Log "Response properties: count=$($response.count), value.Count=$($response.value.Count)"
            
            if ($response.value -and $response.value.Count -gt 0) {
                $repositories += $response.value
                Write-Log "Retrieved $($response.value.Count) repositories (Total so far: $($repositories.Count))"
                
                # List the repository names for debugging
                foreach ($repo in $response.value) {
                    Write-Log "  - Found repository: $($repo.name)"
                }
                
                # If we got fewer repositories than requested, we're done
                if ($response.value.Count -lt $top) {
                    Write-Log "Retrieved fewer repositories than requested, indicating end of results" -Level "INFO"
                    break
                }
                
                $skip += $top
            } else {
                Write-Log "No repositories returned in this batch"
                break
            }
            
        }
        catch {
            Write-Log "Failed to fetch repositories from Azure DevOps: $($_.Exception.Message)" -Level "ERROR"
            Write-Log "Full error details: $($_.Exception.ToString())" -Level "ERROR"
            return @()
        }
    } while ($true)
    
    Write-Log "Found $($repositories.Count) repositories in project $ProjectName" -Level "SUCCESS"
    return $repositories
}

# Function to get specific repositories from Azure DevOps project
function Get-SpecificAzureDevOpsRepositories {
    param(
        [string]$ProjectName,
        [string[]]$RepositoryNames
    )
    
    Write-Log "Fetching specific repositories from Azure DevOps project: $ProjectName"
    Write-Log "Repositories to fetch: $($RepositoryNames -join ', ')"
    
    $repositories = @()
    $notFoundRepos = @()
    
    foreach ($repoName in $RepositoryNames) {
        try {
            $uri = "https://dev.azure.com/$AzureDevOpsOrganization/$ProjectName/_apis/git/repositories/$repoName" + "?api-version=7.0"
            Write-Log "Fetching repository: $repoName"
            $repository = Invoke-AzureDevOpsAPI -Uri $uri
            
            if ($repository) {
                $repositories += $repository
                Write-Log "  - Found repository: $($repository.name)"
            } else {
                $notFoundRepos += $repoName
                Write-Log "  - Repository not found: $repoName" -Level "WARNING"
            }
        }
        catch {
            $notFoundRepos += $repoName
            Write-Log "  - Failed to fetch repository '$repoName': $($_.Exception.Message)" -Level "WARNING"
        }
    }
    
    if ($notFoundRepos.Count -gt 0) {
        Write-Log "Repositories not found or failed to fetch: $($notFoundRepos -join ', ')" -Level "WARNING"
    }
    
    Write-Log "Successfully found $($repositories.Count) out of $($RepositoryNames.Count) requested repositories" -Level "SUCCESS"
    return $repositories
}

# Function to check and handle large files in a repository
function Test-AndHandleLargeFiles {
    param(
        [string]$LocalPath,
        [string]$RepositoryName
    )
    
    Write-Log "Checking for large files in repository: $RepositoryName"
    
    try {
        # Find files larger than 100MB (GitHub's limit)
        $largeFiles = Get-ChildItem -Path $LocalPath -Recurse -File | Where-Object { $_.Length -gt 100MB }
        
        if ($largeFiles.Count -eq 0) {
            Write-Log "No large files found in repository: $RepositoryName" -Level "SUCCESS"
            return $true
        }
        
        Write-Log "Found $($largeFiles.Count) large files in repository: $RepositoryName" -Level "WARNING"
        foreach ($file in $largeFiles) {
            $sizeMB = [math]::Round($file.Length / 1MB, 2)
            Write-Log "  - $($file.Name): $sizeMB MB" -Level "WARNING"
        }
        
        switch ($LargeFileHandling) {
            "Skip" {
                Write-Log "Skipping repository '$RepositoryName' due to large files (LargeFileHandling=Skip)" -Level "WARNING"
                return $false
            }
            
            "ConvertToLFS" {
                Write-Log "Converting large files to Git LFS for repository: $RepositoryName" -Level "INFO"
                
                # Initialize Git LFS
                Push-Location $LocalPath
                try {
                    # Install Git LFS in this repository
                    $lfsInitResult = & git lfs install 2>&1
                    if ($LASTEXITCODE -ne 0) {
                        Write-Log "Failed to initialize Git LFS: $($lfsInitResult -join "`n")" -Level "ERROR"
                        return $false
                    }
                    
                    # Create a list of files to migrate to LFS
                    $filesToMigrate = @()
                    foreach ($file in $largeFiles) {
                        $relativePath = $file.FullName.Replace("$LocalPath\", "").Replace("$LocalPath/", "").Replace('\', '/')
                        $filesToMigrate += $relativePath
                        Write-Log "Will migrate to LFS: $relativePath ($([math]::Round($file.Length / 1MB, 2)) MB)"
                    }
                    
                    # First, ensure working directory is completely clean
                    $statusResult = & git status --porcelain 2>&1
                    if ($statusResult -and $statusResult.Count -gt 0) {
                        Write-Log "Found uncommitted changes, committing them first..." -Level "INFO"
                        $addAllResult = & git add . 2>&1
                        $commitTempResult = & git commit -m "Temporary commit before LFS migration" 2>&1
                        Write-Log "Committed uncommitted changes" -Level "INFO"
                    }
                    
                    # Double-check that working directory is clean
                    $cleanCheckResult = & git status --porcelain 2>&1
                    if ($cleanCheckResult -and $cleanCheckResult.Count -gt 0) {
                        Write-Log "Working directory still not clean after commit attempt" -Level "WARNING"
                        Write-Log "Status: $($cleanCheckResult -join "`n")" -Level "WARNING"
                        
                        # Force clean the working directory
                        Write-Log "Attempting to force clean working directory..." -Level "INFO"
                        $resetResult = & git reset --hard HEAD 2>&1
                        $cleanResult = & git clean -fd 2>&1
                        Write-Log "Reset result: $($resetResult -join ' ')" -Level "INFO"
                        Write-Log "Clean result: $($cleanResult -join ' ')" -Level "INFO"
                    }
                    
                    # Use git lfs migrate to convert existing files in history
                    Write-Log "Migrating large files to Git LFS using git lfs migrate..." -Level "INFO"
                    
                    # Build the migrate command - include all refs and use --yes flag
                    $migrateArgs = @("lfs", "migrate", "import", "--everything", "--yes")
                    
                    # Add each file to the migrate command
                    foreach ($fileToMigrate in $filesToMigrate) {
                        $migrateArgs += "--include=$fileToMigrate"
                    }
                    
                    Write-Log "Running: git $($migrateArgs -join ' ')" -Level "INFO"
                    $migrateResult = & git @migrateArgs 2>&1
                    
                    if ($LASTEXITCODE -eq 0) {
                        Write-Log "Successfully migrated large files to Git LFS" -Level "SUCCESS"
                        Write-Log "Migration output: $($migrateResult -join "`n")" -Level "INFO"
                        
                        # Verify the files are now in LFS
                        $lfsLsResult = & git lfs ls-files 2>&1
                        if ($lfsLsResult) {
                            Write-Log "Files in LFS: $($lfsLsResult -join "`n")" -Level "SUCCESS"
                        }
                        
                        return $true
                    } else {
                        Write-Log "Git LFS migration failed: $($migrateResult -join "`n")" -Level "ERROR"
                        
                        # Fallback: Try a more aggressive approach
                        Write-Log "Attempting alternative LFS migration approach..." -Level "INFO"
                        
                        # Reset and track files, then rewrite history
                        foreach ($fileToMigrate in $filesToMigrate) {
                            # Track the file pattern
                            $trackResult = & git lfs track $fileToMigrate 2>&1
                            Write-Log "Tracked '$fileToMigrate' result: $($trackResult -join ' ')" -Level "INFO"
                        }
                        
                        # Add .gitattributes
                        $addAttrResult = & git add .gitattributes 2>&1
                        $commitAttrResult = & git commit -m "Add LFS tracking" 2>&1
                        
                        # Try migrate again with --no-rewrite to avoid rewriting history
                        $simpleMigrateArgs = @("lfs", "migrate", "import", "--no-rewrite")
                        foreach ($fileToMigrate in $filesToMigrate) {
                            $simpleMigrateArgs += "--include=$fileToMigrate"
                        }
                        
                        $simpleMigrateResult = & git @simpleMigrateArgs 2>&1
                        if ($LASTEXITCODE -eq 0) {
                            Write-Log "Alternative LFS migration succeeded" -Level "SUCCESS"
                            return $true
                        } else {
                            Write-Log "Alternative migration also failed: $($simpleMigrateResult -join "`n")" -Level "ERROR"
                            
                            # Final fallback: warn user about manual intervention needed
                            Write-Log "Automated LFS conversion failed. The repository contains large files that need manual conversion." -Level "ERROR"
                            Write-Log "Consider using 'Skip' mode or manually converting the repository before migration." -Level "ERROR"
                            return $false
                        }
                    }
                }
                finally {
                    Pop-Location
                }
            }
            
            "WarnAndContinue" {
                Write-Log "Continuing migration despite large files (LargeFileHandling=WarnAndContinue)" -Level "WARNING"
                Write-Log "Note: Push may fail due to GitHub's 100MB file size limit" -Level "WARNING"
                return $true
            }
        }
    }
    catch {
        Write-Log "Error checking for large files in repository '$RepositoryName': $($_.Exception.Message)" -Level "ERROR"
        return $true  # Continue on error
    }
    
    return $true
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
            private = $false
            visibility = "internal"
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
        [object]$AzureDevOpsRepo,
        [object]$GitHubRepo
    )
    
    $repoName = $AzureDevOpsRepo.name
    $localPath = Join-Path $TempDirectory $repoName
    
    try {
        Write-Log "Starting migration of repository: $repoName"
        
        # Remove local directory if it exists
        if (Test-Path $localPath) {
            Write-Log "Removing existing local directory: $localPath"
            Remove-Item -Path $localPath -Recurse -Force
        }
        
        # Get clone URL from Azure DevOps
        $adoCloneUrl = $AzureDevOpsRepo.remoteUrl
        
        if (-not $adoCloneUrl) {
            throw "No clone URL found for repository $repoName"
        }
        
        Write-Log "Original clone URL: $adoCloneUrl"
        
        # Clean the URL by removing any existing authentication
        $cleanUrl = $adoCloneUrl -replace "https://[^@]+@", "https://"
        
        # Insert token into Azure DevOps URL for authentication
        # Azure DevOps uses empty username with PAT as password
        $adoAuthUrl = $cleanUrl -replace "https://", "https://:$AzureDevOpsToken@"
        
        Write-Log "Using cleaned and authenticated URL for clone"
        
        # Clone from Azure DevOps (regular clone first to check for large files)
        Write-Log "Cloning repository from Azure DevOps: $repoName"
        $cloneResult = & git clone $adoAuthUrl $localPath 2>&1
        if ($LASTEXITCODE -ne 0) {
            throw "Git clone failed: $($cloneResult -join "`n")"
        }
        
        # Check and handle large files based on the specified strategy
        if (-not (Test-AndHandleLargeFiles -LocalPath $localPath -RepositoryName $repoName)) {
            Write-Log "Skipping repository '$repoName' due to large file handling policy" -Level "WARNING"
            $Script:SkippedCount++
            # Clean up and return early
            if (Test-Path $localPath) {
                try {
                    Remove-Item -Path $localPath -Recurse -Force
                    Write-Log "Cleaned up local directory: $localPath"
                }
                catch {
                    Write-Log "Failed to clean up local directory: $localPath - $($_.Exception.Message)" -Level "WARNING"
                }
            }
            return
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
            $pushResult = & git push --all github 2>&1
            if ($LASTEXITCODE -ne 0) {
                # If push fails due to large files, provide helpful error message
                if ($pushResult -match "file size limit|Large files detected|GH001") {
                    throw "Git push failed due to large files. Consider using -LargeFileHandling 'ConvertToLFS' or 'Skip' parameter: $($pushResult -join "`n")"
                }
                throw "Git push failed: $($pushResult -join "`n")"
            }
            
            # Also push tags
            Write-Log "Pushing tags to GitHub: $repoName"
            $pushTagsResult = & git push --tags github 2>&1
            if ($LASTEXITCODE -ne 0) {
                Write-Log "Warning: Failed to push tags: $($pushTagsResult -join "`n")" -Level "WARNING"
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
    
    # Check Git LFS if ConvertToLFS option is selected
    if ($LargeFileHandling -eq "ConvertToLFS") {
        try {
            $lfsVersion = & git lfs version 2>&1
            if ($LASTEXITCODE -ne 0) {
                throw "Git LFS is not installed or not in PATH"
            }
            Write-Log "Git LFS version: $lfsVersion"
        }
        catch {
            Write-Log "Git LFS validation failed: $($_.Exception.Message)" -Level "ERROR"
            Write-Log "Git LFS is required for ConvertToLFS option. Please install Git LFS or choose a different LargeFileHandling option." -Level "ERROR"
            return $false
        }
    }
    
    # Test Azure DevOps connectivity
    try {
        Write-Log "Testing Azure DevOps connectivity..."
        Write-Log "Organization: $AzureDevOpsOrganization"
        Write-Log "Project: $AzureDevOpsProject"
        
        # First test just getting the project info
        # URL encode the project name in case it has spaces or special characters
        $encodedProject = [System.Web.HttpUtility]::UrlEncode($AzureDevOpsProject)
        $projectUri = "https://dev.azure.com/$AzureDevOpsOrganization/_apis/projects/$encodedProject" + "?api-version=7.0"
        Write-Log "Testing project API: $projectUri"
        $project = Invoke-AzureDevOpsAPI -Uri $projectUri
        Write-Log "Successfully connected to Azure DevOps project: $($project.name)"
        
        # Test the API response structure
        if (-not (Test-AzureDevOpsAPI -ProjectName $AzureDevOpsProject)) {
            Write-Log "Azure DevOps API structure test failed" -Level "ERROR"
            return $false
        }
    }
    catch {
        Write-Log "Failed to connect to Azure DevOps: $($_.Exception.Message)" -Level "ERROR"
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
    
    Write-Log "All prerequisites validated successfully" -Level "SUCCESS"
    return $true
}

# Main execution function
function Start-Migration {
    Write-Log "Starting Azure DevOps to GitHub migration process" -Level "SUCCESS"
    Write-Log "Source: Azure DevOps Organization: $AzureDevOpsOrganization (Project: $AzureDevOpsProject)"
    Write-Log "Destination: GitHub Organization: $GitHubOrganization"
    Write-Log "Temporary Directory: $TempDirectory"
    Write-Log "Log File: $LogFile"
    
    if ($RepositoryNames.Count -gt 0) {
        Write-Log "Specific repositories to migrate: $($RepositoryNames -join ', ')" -Level "INFO"
    } else {
        Write-Log "All repositories in the project will be migrated" -Level "INFO"
    }
    
    # Validate prerequisites
    if (-not (Test-Prerequisites)) {
        Write-Log "Prerequisites validation failed. Exiting." -Level "ERROR"
        return
    }
    
    # Get repositories from Azure DevOps
    if ($RepositoryNames.Count -gt 0) {
        # Get specific repositories
        Write-Log "Fetching specific repositories from Azure DevOps project: $AzureDevOpsProject"
        $repositories = Get-SpecificAzureDevOpsRepositories -ProjectName $AzureDevOpsProject -RepositoryNames $RepositoryNames
    } else {
        # Get all repositories
        Write-Log "Fetching all repositories from Azure DevOps project: $AzureDevOpsProject"
        $repositories = Get-AzureDevOpsRepositories -ProjectName $AzureDevOpsProject
    }
    
    if ($repositories.Count -eq 0) {
        Write-Log "No repositories found to migrate. Exiting." -Level "WARNING"
        return
    }
    
    # Process each repository
    $totalRepos = $repositories.Count
    $currentRepo = 0
    
    foreach ($adoRepo in $repositories) {
        $currentRepo++
        Write-Log "Processing repository $currentRepo of $totalRepos : $($adoRepo.name)"
        
        try {
            # Create GitHub repository
            $ghRepo = New-GitHubRepository -Name $adoRepo.name -Description $adoRepo.description
            
            # Migrate repository content
            Copy-Repository -AzureDevOpsRepo $adoRepo -GitHubRepo $ghRepo
        }
        catch {
            Write-Log "Failed to process repository '$($adoRepo.name)': $($_.Exception.Message)" -Level "ERROR"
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