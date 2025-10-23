#Requires -Version 5.1

<#
.SYNOPSIS
    Migrates repositories from one GitHub organization to another
.DESCRIPTION
    This script migrates repositories from a source GitHub organization to a destination GitHub organization.
    It creates mirror repositories in the destination organization and pushes all content from the source.
.PARAMETER SourceGitHubOrganization
    The source GitHub organization name to migrate from
.PARAMETER DestinationGitHubOrganization
    The destination GitHub organization where repositories will be created
.PARAMETER RepositoryNames
    Array of specific repository names to migrate (if not specified, all repositories in the source organization will be migrated)
.PARAMETER SourceGitHubToken
    Personal Access Token for the source GitHub organization (needs read access to repositories)
.PARAMETER DestinationGitHubToken
    Personal Access Token for the destination GitHub organization (needs write access to create repositories)
.PARAMETER TempDirectory
    Temporary directory for cloning repositories (default: current directory\temp)
.PARAMETER LogFile
    Path to log file (default: migration.log)
.PARAMETER LargeFileHandling
    How to handle large files (>100MB): Skip (skip repos with large files), ConvertToLFS (convert to Git LFS), WarnAndContinue (default - warn but continue with other files)
.EXAMPLE
    .\MigrateGHtoGH.ps1 -SourceGitHubOrganization "source-org" -DestinationGitHubOrganization "dest-org" -RepositoryNames @("repo1", "repo2", "repo3") -SourceGitHubToken "your-source-token" -DestinationGitHubToken "your-dest-token"
.EXAMPLE
    .\MigrateGHtoGH.ps1 -SourceGitHubOrganization "source-org" -DestinationGitHubOrganization "dest-org" -LargeFileHandling "ConvertToLFS" -SourceGitHubToken "your-source-token" -DestinationGitHubToken "your-dest-token"
#>

param(
    [Parameter(Mandatory = $true)]
    [string]$SourceGitHubOrganization,
    
    [Parameter(Mandatory = $true)]
    [string]$DestinationGitHubOrganization,
    
    [Parameter(Mandatory = $false)]
    [string[]]$RepositoryNames = @(),
    
    [Parameter(Mandatory = $true)]
    [string]$SourceGitHubToken,
    
    [Parameter(Mandatory = $true)]
    [string]$DestinationGitHubToken,
    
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

# Function to make REST API calls to source GitHub
function Invoke-SourceGitHubAPI {
    param(
        [string]$Uri,
        [string]$Method = "GET",
        [hashtable]$Body = $null
    )
    
    try {
        $headers = @{
            "Authorization" = "token $SourceGitHubToken"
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
        Write-Log "Source GitHub API call failed: $Uri - $($_.Exception.Message)" -Level "ERROR"
        throw
    }
}

# Function to make REST API calls to destination GitHub
function Invoke-DestinationGitHubAPI {
    param(
        [string]$Uri,
        [string]$Method = "GET",
        [hashtable]$Body = $null
    )
    
    try {
        $headers = @{
            "Authorization" = "token $DestinationGitHubToken"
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
        Write-Log "Destination GitHub API call failed: $Uri - $($_.Exception.Message)" -Level "ERROR"
        throw
    }
}

# Function to get all repositories from source GitHub organization
function Get-SourceGitHubRepositories {
    param([string]$OrganizationName)
    
    Write-Log "Fetching repositories from source GitHub organization: $OrganizationName"
    
    $repositories = @()
    $page = 1
    $perPage = 100
    $maxPages = 100  # Safety limit to prevent infinite loops
    
    do {
        if ($page -gt $maxPages) {
            Write-Log "Maximum pages reached. Breaking loop to prevent infinite loop." -Level "WARNING"
            break
        }
        
        try {
            $uri = "https://api.github.com/orgs/$OrganizationName/repos?page=$page&per_page=$perPage"
            Write-Log "Making API call to: $uri"
            $response = Invoke-SourceGitHubAPI -Uri $uri
            
            if ($response -and $response.Count -gt 0) {
                $repositories += $response
                Write-Log "Retrieved $($response.Count) repositories from page $page (Total so far: $($repositories.Count))"
                
                # List the repository names for debugging
                foreach ($repo in $response) {
                    Write-Log "  - Found repository: $($repo.name)"
                }
                
                # If we got fewer repositories than requested, we're done
                if ($response.Count -lt $perPage) {
                    Write-Log "Retrieved fewer repositories than requested, indicating end of results" -Level "INFO"
                    break
                }
                
                $page++
            } else {
                Write-Log "No repositories returned on page $page"
                break
            }
            
        }
        catch {
            Write-Log "Failed to fetch repositories from source GitHub organization: $($_.Exception.Message)" -Level "ERROR"
            Write-Log "Full error details: $($_.Exception.ToString())" -Level "ERROR"
            return @()
        }
    } while ($true)
    
    Write-Log "Found $($repositories.Count) repositories in source organization $OrganizationName" -Level "SUCCESS"
    return $repositories
}

# Function to get specific repositories from source GitHub organization
function Get-SpecificSourceGitHubRepositories {
    param(
        [string]$OrganizationName,
        [string[]]$RepositoryNames
    )
    
    Write-Log "Fetching specific repositories from source GitHub organization: $OrganizationName"
    Write-Log "Repositories to fetch: $($RepositoryNames -join ', ')"
    
    $repositories = @()
    $notFoundRepos = @()
    
    foreach ($repoName in $RepositoryNames) {
        try {
            $uri = "https://api.github.com/repos/$OrganizationName/$repoName"
            Write-Log "Fetching repository: $repoName"
            $repository = Invoke-SourceGitHubAPI -Uri $uri
            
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

# Function to create repository in destination GitHub organization
function New-DestinationGitHubRepository {
    param(
        [string]$Name,
        [string]$Description = "",
        [bool]$IsPrivate = $false
    )
    
    try {
        # Check if repository already exists
        $checkUri = "https://api.github.com/repos/$DestinationGitHubOrganization/$Name"
        Write-Log "Checking if repository '$Name' already exists in destination GitHub organization..."
        
        try {
            $existingRepo = Invoke-RestMethod -Uri $checkUri -Headers @{
                "Authorization" = "token $DestinationGitHubToken"
                "Accept" = "application/vnd.github.v3+json"
                "User-Agent" = "PowerShell-Migration-Script"
            } -Method "GET"
            
            Write-Log "Repository '$Name' already exists in destination GitHub organization '$DestinationGitHubOrganization'" -Level "WARNING"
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
        
        Write-Log "Creating repository '$Name' in destination GitHub organization '$DestinationGitHubOrganization'"
        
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
        
        $uri = "https://api.github.com/orgs/$DestinationGitHubOrganization/repos"
        $repo = Invoke-DestinationGitHubAPI -Uri $uri -Method "POST" -Body $body
        
        Write-Log "Successfully created repository '$Name' in destination GitHub organization" -Level "SUCCESS"
        return $repo
    }
    catch {
        Write-Log "Failed to create repository '$Name' in destination GitHub organization: $($_.Exception.Message)" -Level "ERROR"
        Write-Log "Full error details: $($_.Exception.ToString())" -Level "ERROR"
        throw
    }
}

# Function to clone and push repository
function Copy-Repository {
    param(
        [object]$SourceGitHubRepo,
        [object]$DestinationGitHubRepo
    )
    
    $repoName = $SourceGitHubRepo.name
    $localPath = Join-Path $TempDirectory $repoName
    
    try {
        Write-Log "Starting migration of repository: $repoName"
        
        # Remove local directory if it exists
        if (Test-Path $localPath) {
            Write-Log "Removing existing local directory: $localPath"
            Remove-Item -Path $localPath -Recurse -Force
        }
        
        # Get clone URL from source GitHub repository
        $sourceCloneUrl = $SourceGitHubRepo.clone_url
        
        if (-not $sourceCloneUrl) {
            throw "No clone URL found for repository $repoName"
        }
        
        Write-Log "Source clone URL: $sourceCloneUrl"
        
        # Insert token into source GitHub URL for authentication
        $sourceAuthUrl = $sourceCloneUrl -replace "https://", "https://$SourceGitHubToken@"
        
        Write-Log "Using authenticated URL for clone from source"
        
        # Clone from source GitHub (mirror clone to get all refs)
        Write-Log "Cloning repository from source GitHub: $repoName"
        $cloneResult = & git clone --mirror $sourceAuthUrl $localPath 2>&1
        if ($LASTEXITCODE -ne 0) {
            throw "Git clone failed: $($cloneResult -join "`n")"
        }
        
        # For mirror clones, we need to work differently
        # Check if we have a bare repository (mirror clone creates bare repo)
        if (Test-Path (Join-Path $localPath "refs")) {
            Write-Log "Mirror clone successful - working with bare repository"
            $workingPath = $localPath
        } else {
            # Regular clone - change to repository directory for file checking
            $workingPath = $localPath
        }
        
        # For large file checking with mirror clones, we need to create a working copy temporarily
        $tempWorkingPath = Join-Path $TempDirectory "$repoName-working"
        Write-Log "Creating temporary working copy for large file analysis: $tempWorkingPath"
        $checkoutResult = & git clone $localPath $tempWorkingPath 2>&1
        if ($LASTEXITCODE -ne 0) {
            Write-Log "Warning: Could not create working copy for large file check: $($checkoutResult -join "`n")" -Level "WARNING"
        } else {
            # Check and handle large files based on the specified strategy
            if (-not (Test-AndHandleLargeFiles -LocalPath $tempWorkingPath -RepositoryName $repoName)) {
                Write-Log "Skipping repository '$repoName' due to large file handling policy" -Level "WARNING"
                $Script:SkippedCount++
                # Clean up and return early
                if (Test-Path $tempWorkingPath) {
                    Remove-Item -Path $tempWorkingPath -Recurse -Force -ErrorAction SilentlyContinue
                }
                if (Test-Path $localPath) {
                    Remove-Item -Path $localPath -Recurse -Force -ErrorAction SilentlyContinue
                }
                return
            }
            
            # Clean up temporary working copy
            Remove-Item -Path $tempWorkingPath -Recurse -Force -ErrorAction SilentlyContinue
        }
        
        # Change to the mirror repository directory
        Push-Location $workingPath
        
        try {
            # Add destination GitHub remote with authentication
            $destinationAuthUrl = $DestinationGitHubRepo.clone_url -replace "https://", "https://$DestinationGitHubToken@"
            Write-Log "Adding destination GitHub remote for: $repoName"
            $remoteResult = & git remote add destination $destinationAuthUrl 2>&1
            if ($LASTEXITCODE -ne 0) {
                throw "Git remote add failed: $($remoteResult -join "`n")"
            }
            
            # Push all refs to destination GitHub (selective push to avoid hidden refs)
            Write-Log "Pushing all refs to destination GitHub: $repoName"
            
            # Push all branches first
            Write-Log "Pushing all branches..."
            $pushBranchesResult = & git push destination --all 2>&1
            if ($LASTEXITCODE -ne 0) {
                # If push fails due to large files, provide helpful error message
                if ($pushBranchesResult -match "file size limit|Large files detected|GH001") {
                    throw "Git push failed due to large files. Consider using -LargeFileHandling 'ConvertToLFS' or 'Skip' parameter: $($pushBranchesResult -join "`n")"
                }
                # Check if it's just the pull request refs issue
                if ($pushBranchesResult -match "deny updating a hidden ref") {
                    Write-Log "Warning: Some hidden refs (like pull request refs) were rejected, but this is expected: $($pushBranchesResult -join "`n")" -Level "WARNING"
                } else {
                    throw "Git push branches failed: $($pushBranchesResult -join "`n")"
                }
            }
            
            # Push all tags
            Write-Log "Pushing all tags..."
            $pushTagsResult = & git push destination --tags 2>&1
            if ($LASTEXITCODE -ne 0) {
                Write-Log "Warning: Failed to push some tags: $($pushTagsResult -join "`n")" -Level "WARNING"
            }
            
            # For completeness, try to push any remaining refs except pull request refs
            Write-Log "Attempting to push other refs (excluding pull request refs)..."
            $listRefsResult = & git for-each-ref --format='%(refname)' 2>&1
            if ($LASTEXITCODE -eq 0 -and $listRefsResult) {
                $refsToSkip = @("refs/pull/", "refs/remotes/")
                foreach ($ref in $listRefsResult) {
                    $shouldSkip = $false
                    foreach ($skipPattern in $refsToSkip) {
                        if ($ref -like "*$skipPattern*") {
                            $shouldSkip = $true
                            break
                        }
                    }
                    
                    if (-not $shouldSkip -and $ref -notlike "refs/heads/*" -and $ref -notlike "refs/tags/*") {
                        Write-Log "Attempting to push ref: $ref"
                        $refSpec = "${ref}:${ref}"
                        $pushRefResult = & git push destination $refSpec 2>&1
                        if ($LASTEXITCODE -ne 0) {
                            Write-Log "Warning: Could not push ref $ref : $($pushRefResult -join ' ')" -Level "WARNING"
                        }
                    }
                }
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
        # Clean up local directories
        if (Test-Path $localPath) {
            try {
                Remove-Item -Path $localPath -Recurse -Force
                Write-Log "Cleaned up local directory: $localPath"
            }
            catch {
                Write-Log "Failed to clean up local directory: $localPath - $($_.Exception.Message)" -Level "WARNING"
            }
        }
        $tempWorkingPath = Join-Path $TempDirectory "$repoName-working"
        if (Test-Path $tempWorkingPath) {
            try {
                Remove-Item -Path $tempWorkingPath -Recurse -Force
            }
            catch {
                # Ignore cleanup errors for temporary working copy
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
    
    # Test source GitHub connectivity
    try {
        Write-Log "Testing source GitHub connectivity..."
        Write-Log "Source Organization: $SourceGitHubOrganization"
        
        $sourceTestUri = "https://api.github.com/orgs/$SourceGitHubOrganization"
        $sourceOrg = Invoke-SourceGitHubAPI -Uri $sourceTestUri
        Write-Log "Successfully connected to source GitHub organization: $($sourceOrg.login)"
    }
    catch {
        Write-Log "Failed to connect to source GitHub organization: $($_.Exception.Message)" -Level "ERROR"
        return $false
    }
    
    # Test destination GitHub connectivity
    try {
        Write-Log "Testing destination GitHub connectivity..."
        Write-Log "Destination Organization: $DestinationGitHubOrganization"
        
        $destTestUri = "https://api.github.com/orgs/$DestinationGitHubOrganization"
        $destOrg = Invoke-DestinationGitHubAPI -Uri $destTestUri
        Write-Log "Successfully connected to destination GitHub organization: $($destOrg.login)"
    }
    catch {
        Write-Log "Failed to connect to destination GitHub organization: $($_.Exception.Message)" -Level "ERROR"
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
    Write-Log "Starting GitHub to GitHub migration process" -Level "SUCCESS"
    Write-Log "Source: GitHub Organization: $SourceGitHubOrganization"
    Write-Log "Destination: GitHub Organization: $DestinationGitHubOrganization"
    Write-Log "Temporary Directory: $TempDirectory"
    Write-Log "Log File: $LogFile"
    
    if ($RepositoryNames.Count -gt 0) {
        Write-Log "Specific repositories to migrate: $($RepositoryNames -join ', ')" -Level "INFO"
    } else {
        Write-Log "All repositories in the source organization will be migrated" -Level "INFO"
    }
    
    # Validate prerequisites
    if (-not (Test-Prerequisites)) {
        Write-Log "Prerequisites validation failed. Exiting." -Level "ERROR"
        return
    }
    
    # Get repositories from source GitHub organization
    if ($RepositoryNames.Count -gt 0) {
        # Get specific repositories
        Write-Log "Fetching specific repositories from source GitHub organization: $SourceGitHubOrganization"
        $repositories = Get-SpecificSourceGitHubRepositories -OrganizationName $SourceGitHubOrganization -RepositoryNames $RepositoryNames
    } else {
        # Get all repositories
        Write-Log "Fetching all repositories from source GitHub organization: $SourceGitHubOrganization"
        $repositories = Get-SourceGitHubRepositories -OrganizationName $SourceGitHubOrganization
    }
    
    if ($repositories.Count -eq 0) {
        Write-Log "No repositories found to migrate. Exiting." -Level "WARNING"
        return
    }
    
    # Process each repository
    $totalRepos = $repositories.Count
    $currentRepo = 0
    
    foreach ($sourceRepo in $repositories) {
        $currentRepo++
        Write-Log "Processing repository $currentRepo of $totalRepos : $($sourceRepo.name)"
        
        try {
            # Create destination GitHub repository
            $destRepo = New-DestinationGitHubRepository -Name $sourceRepo.name -Description $sourceRepo.description -IsPrivate $sourceRepo.private
            
            # Migrate repository content
            Copy-Repository -SourceGitHubRepo $sourceRepo -DestinationGitHubRepo $destRepo
        }
        catch {
            Write-Log "Failed to process repository '$($sourceRepo.name)': $($_.Exception.Message)" -Level "ERROR"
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