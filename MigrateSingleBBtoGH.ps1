#Requires -Version 5.1

<#
.SYNOPSIS
    Migrates a specific repository from Bitbucket Server to GitHub
.DESCRIPTION
    This script migrates a single specified repository from a Bitbucket Server project to a GitHub organization.
    It creates a mirror repository in GitHub, applies rulesets, and pushes all content from Bitbucket to GitHub.
.PARAMETER BitbucketUrl
    The base URL of your Bitbucket Server instance (e.g., https://bitbucket.company.com)
.PARAMETER BitbucketProject
    The Bitbucket project key containing            # Add GitHub remote with authentication to mirror repository
            $githubAuthUrl = $GitHubRepo.clone_url -replace "https://", "https://$GitHubToken@"
            Write-Log "Adding GitHub remote for: $repoName"
            Push-Location $mirrorPath
            $remoteResult = & git remote add github $githubAuthUrl 2>&1
            Pop-Location
            if ($LASTEXITCODE -ne 0) {repository to migrate
.PARAMETER BitbucketRepository
    The specific repository name to migrate from Bitbucket
.PARAMETER GitHubOrganization
    The GitHub organization where the repository will be created
.PARAMETER GitHubRepositoryName
    The name for the repository in GitHub (optional, defaults to original name with project prefix)
.PARAMETER BitbucketToken
    Personal Access Token for Bitbucket Server
.PARAMETER GitHubToken
    Personal Access Token for GitHub
.PARAMETER TempDirectory
    Temporary directory for cloning repositories (default: current directory\temp)
.PARAMETER LogFile
    Path to log file (default: single-repo-migration.log)
.PARAMETER RulesetFile
    Path to the GitHub ruleset JSON file to apply to the repository (default: .\SN.json)
.PARAMETER IncludeProjectPrefix
    Whether to include the Bitbucket project key as a prefix in the GitHub repository name (default: true)
.PARAMETER Private
    Whether the GitHub repository should be private (default: true)
.EXAMPLE
    .\MigrateSingleBBtoGH.ps1 -BitbucketUrl "https://bitbucket.company.com" -BitbucketProject "PROJ" -BitbucketRepository "my-repo" -GitHubOrganization "my-org" -BitbucketToken "your-bb-token" -GitHubToken "your-gh-token"
.EXAMPLE
    .\MigrateSingleBBtoGH.ps1 -BitbucketUrl "https://bitbucket.company.com" -BitbucketProject "PROJ" -BitbucketRepository "my-repo" -GitHubOrganization "my-org" -GitHubRepositoryName "custom-name" -BitbucketToken "your-bb-token" -GitHubToken "your-gh-token" -IncludeProjectPrefix $false
.EXAMPLE
    .\MigrateSingleBBtoGH.ps1 -BitbucketUrl "https://bitbucket.company.com" -BitbucketProject "PROJ" -BitbucketRepository "my-repo" -GitHubOrganization "my-org" -BitbucketToken "your-bb-token" -GitHubToken "your-gh-token" -RulesetFile ".\custom-ruleset.json"
#>

param(
    [Parameter(Mandatory = $true)]
    [string]$BitbucketUrl,
    
    [Parameter(Mandatory = $true)]
    [string]$BitbucketProject,
    
    [Parameter(Mandatory = $true)]
    [string]$BitbucketRepository,
    
    [Parameter(Mandatory = $true)]
    [string]$GitHubOrganization,
    
    [Parameter(Mandatory = $false)]
    [string]$GitHubRepositoryName = "",
    
    [Parameter(Mandatory = $true)]
    [string]$BitbucketToken,
    
    [Parameter(Mandatory = $true)]
    [string]$GitHubToken,
    
    [Parameter(Mandatory = $false)]
    [string]$TempDirectory = (Join-Path $PWD "temp"),
    
    [Parameter(Mandatory = $false)]
    [string]$LogFile = "single-repo-migration.log",
    
    [Parameter(Mandatory = $false)]
    [string]$RulesetFile = ".\SN.json",
    
    [Parameter(Mandatory = $false)]
    [bool]$IncludeProjectPrefix = $true,
    
    [Parameter(Mandatory = $false)]
    [bool]$Private = $true
)

# Global variables for tracking
$Script:MigrationStartTime = Get-Date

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
            "User-Agent" = "PowerShell-Single-Repo-Migration-Script"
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

# Function to get specific repository from Bitbucket
function Get-BitbucketRepository {
    param(
        [string]$ProjectKey,
        [string]$RepositoryName
    )
    
    Write-Log "Fetching repository '$RepositoryName' from Bitbucket project '$ProjectKey'"
    
    try {
        $uri = "$BitbucketUrl/rest/api/1.0/projects/$ProjectKey/repos/$RepositoryName"
        Write-Log "Making API call to: $uri"
        $repository = Invoke-BitbucketAPI -Uri $uri
        
        Write-Log "Successfully retrieved repository: $($repository.name)" -Level "SUCCESS"
        Write-Log "Repository details:"
        Write-Log "  - Name: $($repository.name)"
        Write-Log "  - Description: $($repository.description)"
        Write-Log "  - Default Branch: $($repository.defaultBranch)"
        Write-Log "  - Public: $($repository.public)"
        
        return $repository
    }
    catch {
        Write-Log "Failed to fetch repository '$RepositoryName' from Bitbucket project '$ProjectKey': $($_.Exception.Message)" -Level "ERROR"
        throw
    }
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
        
        # Create the ruleset for the repository
        $uri = "https://api.github.com/repos/$GitHubOrganization/$RepositoryName/rulesets"
        $headers = @{
            "Authorization" = "token $GitHubToken"
            "Accept" = "application/vnd.github+json"
            "User-Agent" = "PowerShell-Single-Repo-Migration-Script"
            "X-GitHub-Api-Version" = "2022-11-28"
        }
        
        $response = Invoke-RestMethod -Uri $uri -Method "POST" -Headers $headers -Body ($rulesetBody | ConvertTo-Json -Depth 10)
        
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
        [string]$Description = "",
        [bool]$IsPrivate = $true
    )
    
    try {
        # Check if repository already exists
        $checkUri = "https://api.github.com/repos/$GitHubOrganization/$Name"
        Write-Log "Checking if repository '$Name' already exists in GitHub..."
        
        try {
            $existingRepo = Invoke-RestMethod -Uri $checkUri -Headers @{
                "Authorization" = "token $GitHubToken"
                "Accept" = "application/vnd.github.v3+json"
                "User-Agent" = "PowerShell-Single-Repo-Migration-Script"
            } -Method "GET"
            
            Write-Log "Repository '$Name' already exists in GitHub organization '$GitHubOrganization'" -Level "WARNING"
            Write-Log "Automatically continuing with existing repository..." -Level "INFO"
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
            private = $IsPrivate
            visibility = if ($IsPrivate) { "private" } else { "public" }
            has_issues = $true
            has_projects = $true
            has_wiki = $true
            auto_init = $false
        }
        
        $uri = "https://api.github.com/orgs/$GitHubOrganization/repos"
        $repo = Invoke-GitHubAPI -Uri $uri -Method "POST" -Body $body
        
        Write-Log "Successfully created repository '$Name' in GitHub" -Level "SUCCESS"
        Write-Log "Repository URL: $($repo.html_url)"
        return $repo
    }
    catch {
        Write-Log "Failed to create repository '$Name' in GitHub: $($_.Exception.Message)" -Level "ERROR"
        Write-Log "Full error details: $($_.Exception.ToString())" -Level "ERROR"
        throw
    }
}

# Function to check for large files and setup Git LFS
function Test-AndSetupLFS {
    param(
        [string]$RepositoryPath,
        [string]$MirrorPath
    )
    
    # Store current location to restore later
    $originalLocation = Get-Location
    
    try {
        Write-Log "Checking for large files (>100MB) that require Git LFS..."
        
        # Change to repository directory for Git operations
        Write-Log "Changing to repository directory: $RepositoryPath"
        Set-Location $RepositoryPath
        
        # Verify we're in a Git repository
        $gitStatus = & git status --porcelain 2>&1
        if ($LASTEXITCODE -ne 0) {
            Write-Log "Not in a valid Git repository: $($gitStatus -join "`n")" -Level "ERROR"
            Set-Location $originalLocation
            return $false
        }
        
        # Check if git-lfs is installed
        $lfsVersion = & git lfs version 2>&1
        if ($LASTEXITCODE -ne 0) {
            Write-Log "Git LFS is not installed. Please install Git LFS to handle large files." -Level "ERROR"
            Write-Log "Download from: https://git-lfs.github.com/" -Level "ERROR"
            Set-Location $originalLocation
            return $false
        }
        Write-Log "Git LFS version: $lfsVersion"
        
        # Find large files in the repository
        $largeFiles = @()
        $allRefs = & git for-each-ref --format='%(refname)' 2>&1
        
        foreach ($ref in $allRefs) {
            if ($ref -match '^refs/') {
                Write-Log "Checking large files in ref: $ref"
                $files = & git ls-tree -r -l $ref 2>&1 | Where-Object { 
                    $_ -match '^\d+\s+\w+\s+\w+\s+(\d+)\s+(.+)$' -and [int64]$matches[1] -gt 104857600 
                }
                
                foreach ($file in $files) {
                    if ($file -match '^\d+\s+\w+\s+\w+\s+(\d+)\s+(.+)$') {
                        $size = [int64]$matches[1]
                        $path = $matches[2]
                        $sizeMB = [math]::Round($size / 1MB, 2)
                        
                        if ($largeFiles -notcontains $path) {
                            $largeFiles += $path
                            Write-Log "Found large file: $path ($sizeMB MB)" -Level "WARNING"
                        }
                    }
                }
            }
        }
        
        if ($largeFiles.Count -gt 0) {
            Write-Log "Found $($largeFiles.Count) large files that need Git LFS" -Level "WARNING"
            
            # Initialize Git LFS
            Write-Log "Initializing Git LFS..."
            $lfsInit = & git lfs install 2>&1
            if ($LASTEXITCODE -ne 0) {
                Write-Log "Failed to initialize Git LFS: $($lfsInit -join "`n")" -Level "ERROR"
                Set-Location $originalLocation
                return $false
            }
            
            # Track large files with LFS
            foreach ($file in $largeFiles) {
                Write-Log "Tracking large file with LFS: $file"
                $trackResult = & git lfs track $file 2>&1
                if ($LASTEXITCODE -ne 0) {
                    Write-Log "Failed to track file with LFS: $file - $($trackResult -join "`n")" -Level "WARNING"
                }
            }
            
            # Add .gitattributes if it was created/modified
            if (Test-Path ".gitattributes") {
                Write-Log "Adding .gitattributes file for LFS tracking"
                $addResult = & git add .gitattributes 2>&1
                if ($LASTEXITCODE -eq 0) {
                    $commitResult = & git commit -m "Add Git LFS tracking for large files" 2>&1
                    if ($LASTEXITCODE -ne 0) {
                        Write-Log "Failed to commit .gitattributes: $($commitResult -join "`n")" -Level "WARNING"
                    }
                } else {
                    Write-Log "Failed to add .gitattributes: $($addResult -join "`n")" -Level "WARNING"
                }
            }
            
            # Migrate existing large files to LFS
            Write-Log "Migrating existing large files to Git LFS..."
            $migrateResult = & git lfs migrate import --everything --above=100MB 2>&1
            if ($LASTEXITCODE -eq 0) {
                Write-Log "Successfully migrated large files to LFS across all branches" -Level "SUCCESS"
                
                # Add and commit any remaining changes
                Write-Log "Staging and committing LFS migration changes..."
                $addAllResult = & git add . 2>&1
                if ($LASTEXITCODE -eq 0) {
                    $commitAllResult = & git commit -m "Migrate large files to Git LFS" 2>&1
                    if ($LASTEXITCODE -ne 0 -and $commitAllResult -notlike "*nothing to commit*") {
                        Write-Log "Failed to commit LFS migration: $($commitAllResult -join "`n")" -Level "WARNING"
                    }
                } else {
                    Write-Log "Failed to stage LFS migration changes: $($addAllResult -join "`n")" -Level "WARNING"
                }
                
                # Sync all migrated branches back to the mirror repository
                Write-Log "Syncing LFS migration back to mirror repository..."
                $syncResult = & git push --all --force $MirrorPath 2>&1
                if ($LASTEXITCODE -ne 0) {
                    Write-Log "Failed to sync LFS migration to mirror: $($syncResult -join "`n")" -Level "WARNING"
                    Write-Log "LFS migration may not be included in final push" -Level "WARNING"
                } else {
                    Write-Log "Successfully synced all branches with LFS migration to mirror" -Level "SUCCESS"
                }
            } else {
                Write-Log "Failed to migrate files to LFS: $($migrateResult -join "`n")" -Level "ERROR"
                Write-Log "Continuing without LFS migration..." -Level "WARNING"
            }
            
            Write-Log "Git LFS setup completed for large files" -Level "SUCCESS"
            Set-Location $originalLocation
            return $true
        } else {
            Write-Log "No large files found that require Git LFS" -Level "INFO"
            Set-Location $originalLocation
            return $true
        }
    }
    catch {
        Write-Log "Error during LFS setup: $($_.Exception.Message)" -Level "ERROR"
        Set-Location $originalLocation
        return $false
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
        
        # Clone from Bitbucket (full clone with working tree for LFS support)
        Write-Log "Cloning repository from Bitbucket: $repoName"
        Write-Log "Clone URL: $($bitbucketCloneUrl -replace '://.*@', '://***@')" # Hide credentials in log
        $cloneResult = & git clone --mirror $bitbucketAuthUrl "$localPath.git" 2>&1
        if ($LASTEXITCODE -ne 0) {
            throw "Git clone failed: $($cloneResult -join "`n")"
        }
        
        # Create working directory and clone from the mirror
        Write-Log "Creating working directory for LFS operations..."
        $workingPath = $localPath
        $mirrorPath = "$localPath.git"
        
        $workingCloneResult = & git clone $mirrorPath $workingPath 2>&1
        if ($LASTEXITCODE -ne 0) {
            throw "Working directory clone failed: $($workingCloneResult -join "`n")"
        }
        
        # Change to working repository directory
        Push-Location $workingPath
        
        try {
            # Get repository information
            Write-Log "Analyzing repository structure..."
            $branchResult = & git branch -r 2>&1
            if ($LASTEXITCODE -eq 0) {
                $branches = $branchResult | Where-Object { $_ -notmatch "HEAD" } | ForEach-Object { $_.Trim() }
                Write-Log "Found $($branches.Count) remote branches: $($branches -join ', ')"
            }
            
            $tagResult = & git tag 2>&1
            if ($LASTEXITCODE -eq 0) {
                $tags = $tagResult | Where-Object { $_.Trim() -ne "" }
                Write-Log "Found $($tags.Count) tags: $($tags -join ', ')"
            }
            
            # Add GitHub remote with authentication to mirror repository
            $githubAuthUrl = $GitHubRepo.clone_url -replace "https://", "https://$GitHubToken@"
            Write-Log "Adding GitHub remote for: $repoName"
            
            # Temporarily change to mirror directory to add remote
            Pop-Location  # Exit working directory
            Push-Location $mirrorPath  # Enter mirror directory
            $remoteResult = & git remote add github $githubAuthUrl 2>&1
            if ($LASTEXITCODE -ne 0) {
                Pop-Location
                throw "Git remote add failed: $($remoteResult -join "`n")"
            }
            Pop-Location  # Exit mirror directory
            Push-Location $workingPath  # Return to working directory
            
            # Check for large files and setup Git LFS
            Write-Log "Checking for large files and setting up Git LFS if needed..."
            $lfsSetup = Test-AndSetupLFS -RepositoryPath $workingPath -MirrorPath $mirrorPath
            if (-not $lfsSetup) {
                Write-Log "Git LFS setup failed - attempting push without LFS (may fail for large files)" -Level "WARNING"
            }
            
            # Push all refs to GitHub from the mirror
            Write-Log "Pushing all branches and tags to GitHub: $repoName"
            
            # Verify remote exists in mirror before pushing
            Push-Location $mirrorPath
            $remoteCheck = & git remote -v 2>&1
            Write-Log "Mirror repository remotes: $($remoteCheck -join "; ")"
            
            # Push from the mirror to preserve all refs
            $pushResult = & git push --mirror github 2>&1
            Pop-Location
            
            if ($LASTEXITCODE -ne 0) {
                Write-Log "Mirror push output: $($pushResult -join "`n")" -Level "WARNING"
                
                # Check if failure is due to large files
                $pushResultString = $pushResult -join "`n"
                if ($pushResultString -like "*Large files detected*" -or $pushResultString -like "*file size limit*") {
                    Write-Log "Push failed due to large files. Attempting Git LFS migration..." -Level "WARNING"
                    
                    # Try to migrate large files to LFS retroactively in working directory
                    Write-Log "Attempting to migrate large files to Git LFS..."
                    $migrateLFS = & git lfs migrate import --everything --above=100MB 2>&1
                    if ($LASTEXITCODE -eq 0) {
                        Write-Log "Successfully migrated large files to LFS" -Level "SUCCESS"
                        
                        # Push the LFS migration to the mirror
                        $pushToMirrorResult = & git push $mirrorPath HEAD:master --force 2>&1
                        Write-Log "Sync with mirror result: $($pushToMirrorResult -join "`n")"
                        
                        # Retry push from mirror
                        Write-Log "Retrying push with LFS..."
                        Push-Location $mirrorPath
                        $retryPushResult = & git push --mirror github 2>&1
                        Pop-Location
                        if ($LASTEXITCODE -eq 0) {
                            Write-Log "Successfully pushed with Git LFS" -Level "SUCCESS"
                        } else {
                            Write-Log "Push still failed after LFS migration: $($retryPushResult -join "`n")" -Level "ERROR"
                            throw "Failed to push even after Git LFS migration"
                        }
                    } else {
                        Write-Log "LFS migration failed: $($migrateLFS -join "`n")" -Level "ERROR"
                        throw "Failed to migrate large files to LFS"
                    }
                } else {
                    # Try alternative push methods if mirror fails for other reasons
                    Write-Log "Mirror push failed, attempting alternative push methods..." -Level "WARNING"
                    
                    # Push all branches
                    $pushBranchesResult = & git push github --all 2>&1
                    if ($LASTEXITCODE -ne 0) {
                        Write-Log "Push branches failed: $($pushBranchesResult -join "`n")" -Level "WARNING"
                    }
                    
                    # Push all tags
                    $pushTagsResult = & git push github --tags 2>&1
                    if ($LASTEXITCODE -ne 0) {
                        Write-Log "Push tags failed: $($pushTagsResult -join "`n")" -Level "WARNING"
                        throw "All push methods failed"
                    }
                }
            }
            
            Write-Log "Successfully migrated repository: $repoName" -Level "SUCCESS"
            return $true
        }
        finally {
            Pop-Location
        }
    }
    catch {
        Write-Log "Failed to migrate repository '$repoName': $($_.Exception.Message)" -Level "ERROR"
        return $false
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
        
        # Check if Git LFS is available
        $lfsVersion = & git lfs version 2>&1
        if ($LASTEXITCODE -eq 0) {
            Write-Log "Git LFS version: $lfsVersion"
        } else {
            Write-Log "Git LFS not found - will be required for repositories with large files (>100MB)" -Level "WARNING"
            Write-Log "Download Git LFS from: https://git-lfs.github.com/" -Level "WARNING"
        }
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
    
    # Validate ruleset file if provided
    if ($RulesetFile -and (Test-Path $RulesetFile)) {
        try {
            # Test if the ruleset file is valid JSON
            $testRuleset = Get-Content -Path $RulesetFile -Raw | ConvertFrom-Json
            Write-Log "Ruleset file validated: $RulesetFile"
            Write-Log "Ruleset name: $($testRuleset.name)"
        }
        catch {
            Write-Log "Failed to validate ruleset file: $($_.Exception.Message)" -Level "ERROR"
            return $false
        }
    } else {
        Write-Log "Ruleset file not provided or not found - rulesets will be skipped" -Level "WARNING"
    }
    
    Write-Log "All prerequisites validated successfully" -Level "SUCCESS"
    return $true
}

# Function to determine GitHub repository name
function Get-GitHubRepositoryName {
    param(
        [string]$BitbucketRepoName,
        [string]$ProjectKey,
        [string]$CustomName,
        [bool]$IncludePrefix
    )
    
    if ($CustomName) {
        Write-Log "Using custom GitHub repository name: $CustomName"
        return $CustomName
    }
    
    if ($IncludePrefix) {
        $result = "$ProjectKey-$BitbucketRepoName"
        Write-Log "Using GitHub repository name with project prefix: $result"
        return $result
    } else {
        Write-Log "Using original repository name: $BitbucketRepoName"
        return $BitbucketRepoName
    }
}

# Main execution function
function Start-SingleRepositoryMigration {
    Write-Log "Starting single repository migration from Bitbucket to GitHub" -Level "SUCCESS"
    Write-Log "Configuration:"
    Write-Log "  Source: $BitbucketUrl"
    Write-Log "  Bitbucket Project: $BitbucketProject"
    Write-Log "  Bitbucket Repository: $BitbucketRepository"
    Write-Log "  GitHub Organization: $GitHubOrganization"
    Write-Log "  Custom GitHub Name: $(if ($GitHubRepositoryName) { $GitHubRepositoryName } else { 'Not specified' })"
    Write-Log "  Include Project Prefix: $IncludeProjectPrefix"
    Write-Log "  Private Repository: $Private"
    Write-Log "  Temporary Directory: $TempDirectory"
    Write-Log "  Log File: $LogFile"
    Write-Log "  Ruleset File: $(if (Test-Path $RulesetFile) { $RulesetFile } else { 'Not found - will skip rulesets' })"
    
    # Validate prerequisites
    if (-not (Test-Prerequisites)) {
        Write-Log "Prerequisites validation failed. Exiting." -Level "ERROR"
        return $false
    }
    
    try {
        # Get the specific repository from Bitbucket
        $bbRepo = Get-BitbucketRepository -ProjectKey $BitbucketProject -RepositoryName $BitbucketRepository
        
        # Determine GitHub repository name
        $githubRepoName = Get-GitHubRepositoryName -BitbucketRepoName $bbRepo.name -ProjectKey $BitbucketProject -CustomName $GitHubRepositoryName -IncludePrefix $IncludeProjectPrefix
        
        # Create GitHub repository
        Write-Log "Creating GitHub repository: $githubRepoName"
        $ghRepo = New-GitHubRepository -Name $githubRepoName -Description $bbRepo.description -IsPrivate $Private
        
        # Apply ruleset to the newly created repository (if ruleset file exists)
        if (Test-Path $RulesetFile) {
            Write-Log "Applying ruleset to repository '$githubRepoName'..."
            $rulesetApplied = Set-GitHubRepositoryRuleset -RepositoryName $githubRepoName
            if ($rulesetApplied) {
                Write-Log "Ruleset successfully applied to repository '$githubRepoName'" -Level "SUCCESS"
            } else {
                Write-Log "Failed to apply ruleset to repository '$githubRepoName'" -Level "WARNING"
            }
        } else {
            Write-Log "Skipping ruleset application - file not found: $RulesetFile" -Level "INFO"
        }
        
        # Migrate repository content
        Write-Log "Starting repository content migration..."
        $migrationSuccess = Copy-Repository -BitbucketRepo $bbRepo -GitHubRepo $ghRepo
        
        if ($migrationSuccess) {
            $duration = (Get-Date) - $Script:MigrationStartTime
            Write-Log "Migration completed successfully!" -Level "SUCCESS"
            Write-Log "Summary:"
            Write-Log "  - Source: $BitbucketUrl/$BitbucketProject/$BitbucketRepository"
            Write-Log "  - Destination: $($ghRepo.html_url)"
            Write-Log "  - Duration: $($duration.ToString('hh\:mm\:ss'))"
            Write-Log "  - Repository Size: $(if ($bbRepo.size) { "$($bbRepo.size) bytes" } else { "Unknown" })"
            return $true
        } else {
            Write-Log "Migration failed!" -Level "ERROR"
            return $false
        }
    }
    catch {
        Write-Log "Migration failed with error: $($_.Exception.Message)" -Level "ERROR"
        Write-Log "Full error details: $($_.Exception.ToString())" -Level "ERROR"
        return $false
    }
}

# Script entry point
try {
    Write-Log "Single Repository Migration Script Started" -Level "SUCCESS"
    Write-Log "Script Version: 1.0"
    Write-Log "Start Time: $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')"
    
    $success = Start-SingleRepositoryMigration
    
    if ($success) {
        Write-Log "Script execution completed successfully!" -Level "SUCCESS"
        exit 0
    } else {
        Write-Log "Script execution completed with errors!" -Level "ERROR"
        exit 1
    }
}
catch {
    Write-Log "Fatal error occurred: $($_.Exception.Message)" -Level "ERROR"
    Write-Log "Full error details: $($_.Exception.ToString())" -Level "ERROR"
    exit 1
}
finally {
    # Cleanup temp directory
    if (Test-Path $TempDirectory) {
        try {
            $tempFiles = Get-ChildItem -Path $TempDirectory -Recurse
            if ($tempFiles.Count -gt 0) {
                Remove-Item -Path $TempDirectory -Recurse -Force
                Write-Log "Cleaned up temporary directory: $TempDirectory"
            }
        }
        catch {
            Write-Log "Failed to clean up temporary directory: $($_.Exception.Message)" -Level "WARNING"
        }
    }
    
    $endTime = Get-Date
    $totalDuration = $endTime - $Script:MigrationStartTime
    Write-Log "Script execution ended at: $($endTime.ToString('yyyy-MM-dd HH:mm:ss'))"
    Write-Log "Total execution time: $($totalDuration.ToString('hh\:mm\:ss'))"
    Write-Log "Check the log file for details: $LogFile"
}
