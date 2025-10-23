#Requires -Version 5.1

<#
.SYNOPSIS
    Reapplies GitHub rulesets to repositories from a CSV file
.DESCRIPTION
    This script reads repository names from a CSV file and reapplies the ruleset
    defined in the JSON file to each repository in the GitHub organization.
.PARAMETER CsvFilePath
    Path to the CSV file containing repository names
.PARAMETER GitHubOrganization
    The GitHub organization where repositories are located
.PARAMETER GitHubToken
    Personal Access Token for GitHub
.PARAMETER RulesetFile
    Path to the GitHub ruleset JSON file to apply to each repository
.PARAMETER LogFile
    Path to log file (default: ruleset-reapply.log)
.EXAMPLE
    .\Reapply-Rulesets.ps1
.EXAMPLE
    .\Reapply-Rulesets.ps1 -CsvFilePath ".\custom-repos.csv" -RulesetFile ".\custom-ruleset.json"
#>

param(
    [Parameter(Mandatory = $true)]
    [string]$CsvFilePath,
    
    [Parameter(Mandatory = $true)]
    [string]$GitHubOrganization,
    
    [Parameter(Mandatory = $true)]
    [string]$GitHubToken,
    
    [Parameter(Mandatory = $false)]
    [string]$RulesetFile = ".\SN.json",
    
    [Parameter(Mandatory = $false)]
    [string]$LogFile = "ruleset-reapply.log"
)

# Global variables
$Script:SuccessCount = 0
$Script:ErrorCount = 0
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

# Function to get existing rulesets for a repository
function Get-GitHubRepositoryRulesets {
    param(
        [string]$RepositoryName
    )
    
    try {
        $uri = "https://api.github.com/repos/$GitHubOrganization/$RepositoryName/rulesets"
        $headers = @{
            "Authorization" = "token $GitHubToken"
            "Accept" = "application/vnd.github+json"
            "User-Agent" = "PowerShell-Ruleset-Script"
            "X-GitHub-Api-Version" = "2022-11-28"
        }
        
        $rulesets = Invoke-RestMethod -Uri $uri -Method "GET" -Headers $headers
        return $rulesets
    }
    catch {
        if ($_.Exception.Response.StatusCode -eq 404) {
            Write-Log "Repository '$RepositoryName' not found" -Level "WARNING"
            return $null
        }
        throw
    }
}

# Function to delete a ruleset
function Remove-GitHubRepositoryRuleset {
    param(
        [string]$RepositoryName,
        [int]$RulesetId
    )
    
    try {
        $uri = "https://api.github.com/repos/$GitHubOrganization/$RepositoryName/rulesets/$RulesetId"
        $headers = @{
            "Authorization" = "token $GitHubToken"
            "Accept" = "application/vnd.github+json"
            "User-Agent" = "PowerShell-Ruleset-Script"
            "X-GitHub-Api-Version" = "2022-11-28"
        }
        
        Invoke-RestMethod -Uri $uri -Method "DELETE" -Headers $headers | Out-Null
        Write-Log "Deleted existing ruleset (ID: $RulesetId) from repository '$RepositoryName'"
        return $true
    }
    catch {
        Write-Log "Failed to delete ruleset (ID: $RulesetId) from repository '$RepositoryName': $($_.Exception.Message)" -Level "ERROR"
        return $false
    }
}

# Function to apply ruleset to GitHub repository
function Set-GitHubRepositoryRuleset {
    param(
        [string]$RepositoryName,
        [string]$RulesetPath = $RulesetFile
    )
    
    try {
        Write-Log "Processing repository '$RepositoryName'..."
        
        # Check if ruleset file exists
        if (-not (Test-Path $RulesetPath)) {
            Write-Log "Ruleset file not found: $RulesetPath" -Level "ERROR"
            return $false
        }
        
        # Check if repository exists
        $checkUri = "https://api.github.com/repos/$GitHubOrganization/$RepositoryName"
        $checkHeaders = @{
            "Authorization" = "token $GitHubToken"
            "Accept" = "application/vnd.github.v3+json"
            "User-Agent" = "PowerShell-Ruleset-Script"
        }
        
        try {
            Invoke-RestMethod -Uri $checkUri -Method "GET" -Headers $checkHeaders | Out-Null
        }
        catch {
            if ($_.Exception.Response.StatusCode -eq 404) {
                Write-Log "Repository '$RepositoryName' does not exist in organization '$GitHubOrganization'" -Level "WARNING"
                $Script:SkippedCount++
                return $false
            }
            throw
        }
        
        # Get existing rulesets
        $existingRulesets = Get-GitHubRepositoryRulesets -RepositoryName $RepositoryName
        
        # Read and parse the ruleset JSON
        $rulesetContent = Get-Content -Path $RulesetPath -Raw | ConvertFrom-Json
        
        # Delete existing rulesets with the same name
        if ($existingRulesets) {
            foreach ($ruleset in $existingRulesets) {
                if ($ruleset.name -eq $rulesetContent.name) {
                    Write-Log "Found existing ruleset '$($ruleset.name)' (ID: $($ruleset.id)) in repository '$RepositoryName'"
                    $deleteResult = Remove-GitHubRepositoryRuleset -RepositoryName $RepositoryName -RulesetId $ruleset.id
                    
                    # If deletion failed, skip this repository (likely archived or no permissions)
                    if (-not $deleteResult) {
                        Write-Log "Cannot modify repository '$RepositoryName' (may be archived or insufficient permissions)" -Level "WARNING"
                        $Script:SkippedCount++
                        return $false
                    }
                }
            }
        }
        
        # Prepare the ruleset for the specific repository
        $rulesetBody = @{
            name = $rulesetContent.name
            target = $rulesetContent.target
            enforcement = $rulesetContent.enforcement
            conditions = $rulesetContent.conditions
            rules = $rulesetContent.rules
        }
        
        # Add bypass_actors if present
        if ($rulesetContent.bypass_actors) {
            $rulesetBody.bypass_actors = $rulesetContent.bypass_actors
        }
        
        # Create the ruleset for the repository
        $uri = "https://api.github.com/repos/$GitHubOrganization/$RepositoryName/rulesets"
        $headers = @{
            "Authorization" = "token $GitHubToken"
            "Accept" = "application/vnd.github+json"
            "User-Agent" = "PowerShell-Ruleset-Script"
            "X-GitHub-Api-Version" = "2022-11-28"
        }
        
        $response = Invoke-RestMethod -Uri $uri -Method "POST" -Headers $headers -Body ($rulesetBody | ConvertTo-Json -Depth 10)
        
        Write-Log "Successfully applied ruleset '$($rulesetContent.name)' to repository '$RepositoryName' (New ID: $($response.id))" -Level "SUCCESS"
        $Script:SuccessCount++
        return $true
    }
    catch {
        Write-Log "Failed to apply ruleset to repository '$RepositoryName': $($_.Exception.Message)" -Level "ERROR"
        
        # Try to get detailed error information if available
        try {
            if ($_.ErrorDetails.Message) {
                $errorObj = $_.ErrorDetails.Message | ConvertFrom-Json
                Write-Log "API Error Details: $($errorObj.message)" -Level "ERROR"
            }
        }
        catch {
            # If we can't parse error details, just continue
        }
        
        $Script:ErrorCount++
        return $false
    }
}

# Function to validate prerequisites
function Test-Prerequisites {
    Write-Log "Validating prerequisites..."
    
    # Check if CSV file exists
    if (-not (Test-Path $CsvFilePath)) {
        Write-Log "CSV file not found: $CsvFilePath" -Level "ERROR"
        return $false
    }
    Write-Log "CSV file found: $CsvFilePath"
    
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
    
    # Test GitHub connectivity
    try {
        Write-Log "Testing GitHub connectivity..."
        $testUri = "https://api.github.com/orgs/$GitHubOrganization"
        $headers = @{
            "Authorization" = "token $GitHubToken"
            "Accept" = "application/vnd.github.v3+json"
            "User-Agent" = "PowerShell-Ruleset-Script"
        }
        $org = Invoke-RestMethod -Uri $testUri -Method "GET" -Headers $headers
        Write-Log "Successfully connected to GitHub organization: $($org.login)"
    }
    catch {
        Write-Log "Failed to connect to GitHub organization: $($_.Exception.Message)" -Level "ERROR"
        return $false
    }
    
    Write-Log "All prerequisites validated successfully" -Level "SUCCESS"
    return $true
}

# Main execution function
function Start-RulesetReapply {
    Write-Log "Starting ruleset reapply process" -Level "SUCCESS"
    Write-Log "GitHub Organization: $GitHubOrganization"
    Write-Log "CSV File: $CsvFilePath"
    Write-Log "Ruleset File: $RulesetFile"
    Write-Log "Log File: $LogFile"
    
    # Validate prerequisites
    if (-not (Test-Prerequisites)) {
        Write-Log "Prerequisites validation failed. Exiting." -Level "ERROR"
        return
    }
    
    # Read repositories from CSV
    try {
        Write-Log "Reading repositories from CSV file..."
        $csvContent = Get-Content -Path $CsvFilePath
        
        # Parse CSV content (assuming single column with repository names in quotes)
        $repositories = @()
        foreach ($line in $csvContent) {
            $repoName = $line.Trim().Trim('"')
            if ($repoName) {
                $repositories += $repoName
            }
        }
        
        Write-Log "Found $($repositories.Count) repositories in CSV file"
    }
    catch {
        Write-Log "Failed to read CSV file: $($_.Exception.Message)" -Level "ERROR"
        return
    }
    
    if ($repositories.Count -eq 0) {
        Write-Log "No repositories found in CSV file. Exiting." -Level "WARNING"
        return
    }
    
    # Process each repository
    $totalRepos = $repositories.Count
    $currentRepo = 0
    
    foreach ($repoName in $repositories) {
        $currentRepo++
        
        # Skip repositories that start with "ARCH-"
        if ($repoName -like "ARCH-*") {
            Write-Log "Skipping repository $currentRepo of $totalRepos`: $repoName (ARCH- prefix)" -Level "INFO"
            $Script:SkippedCount++
            
            # Progress update
            $percentComplete = [math]::Round(($currentRepo / $totalRepos) * 100, 2)
            Write-Log "Progress: $currentRepo/$totalRepos repositories processed ($percentComplete%)"
            continue
        }
        
        Write-Log "Processing repository $currentRepo of $totalRepos`: $repoName"
        
        # Apply ruleset
        Set-GitHubRepositoryRuleset -RepositoryName $repoName
        
        # Progress update
        $percentComplete = [math]::Round(($currentRepo / $totalRepos) * 100, 2)
        Write-Log "Progress: $currentRepo/$totalRepos repositories processed ($percentComplete%)"
        
        # Small delay to avoid rate limiting
        Start-Sleep -Milliseconds 500
    }
    
    # Final summary
    Write-Log "Ruleset reapply completed!" -Level "SUCCESS"
    Write-Log "Summary:"
    Write-Log "  - Successfully updated: $Script:SuccessCount repositories" -Level "SUCCESS"
    Write-Log "  - Failed updates: $Script:ErrorCount repositories" -Level $(if ($Script:ErrorCount -gt 0) { "ERROR" } else { "INFO" })
    Write-Log "  - Skipped repositories: $Script:SkippedCount repositories" -Level "INFO"
    Write-Log "Total repositories processed: $($Script:SuccessCount + $Script:ErrorCount + $Script:SkippedCount)"
}

# Script entry point
Start-RulesetReapply

Write-Log "Script execution completed. Check the log file for details: $LogFile"
