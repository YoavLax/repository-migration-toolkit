<#
.SYNOPSIS
    Enables GitHub Advanced Security features across multiple repositories
.DESCRIPTION
    This script enables comprehensive GitHub Advanced Security features for repositories listed
    in a CSV file. It can enable organization-level settings and repository-level features including:
    - Advanced Security
    - Secret Scanning (with push protection, validity checks, and AI detection)
    - Code Scanning (CodeQL with custom runner configuration)
    - Dependabot alerts
    - Code Security features
.PARAMETER CsvFilePath
    Path to CSV file containing repository names to enable Advanced Security on
.PARAMETER GitHubOrganization
    The GitHub organization where the repositories are located
.PARAMETER WhatIf
    If specified, shows what would be done without making any changes
.PARAMETER EnableOrgLevelSettings
    If specified, enables organization-level Advanced Security settings (default: true)
.EXAMPLE
    .\Enable-GitHubAdvancedSecurity-Ultimate.ps1 -CsvFilePath "repos.csv" -GitHubOrganization "myorg"
.EXAMPLE
    .\Enable-GitHubAdvancedSecurity-Ultimate.ps1 -CsvFilePath "repos.csv" -GitHubOrganization "myorg" -WhatIf
#>

param(
    [Parameter(Mandatory=$true)]
    [string]$CsvFilePath,
    [Parameter(Mandatory=$true)]
    [string]$GitHubOrganization,
    [switch]$WhatIf = $false,
    [switch]$EnableOrgLevelSettings = $true
)

function Write-ColorLog {
    param([string]$Message, [string]$Color = "White", [string]$Level = "INFO")
    $timestamp = Get-Date -Format "yyyy-MM-dd HH:mm:ss"
    $logEntry = "[$timestamp] [$Level] $Message"
    
    switch ($Color) {
        "Red" { Write-Host $logEntry -ForegroundColor Red }
        "Green" { Write-Host $logEntry -ForegroundColor Green }
        "Yellow" { Write-Host $logEntry -ForegroundColor Yellow }
        "Blue" { Write-Host $logEntry -ForegroundColor Blue }
        "Cyan" { Write-Host $logEntry -ForegroundColor Cyan }
        default { Write-Host $logEntry }
    }
}

# Test GitHub CLI
try {
    gh auth status 2>$null
    if ($LASTEXITCODE -ne 0) { throw "Not authenticated" }
    Write-ColorLog "✓ GitHub CLI is authenticated" "Green"
} catch {
    Write-ColorLog "✗ GitHub CLI authentication required. Run 'gh auth login'" "Red"
    exit 1
}

# Check CSV file
if (-not (Test-Path $CsvFilePath)) {
    Write-ColorLog "✗ CSV file not found: $CsvFilePath" "Red"
    exit 1
}

$repositories = Get-Content $CsvFilePath | ForEach-Object { $_.Trim('"').Trim() } | Where-Object { $_ -ne "" }
Write-ColorLog "✓ Found $($repositories.Count) repositories to process" "Green"

# Function to enable organization-level Advanced Security settings
function Enable-OrgAdvancedSecurity {
    param([string]$Organization)
    
    if ($WhatIf) {
        Write-ColorLog "WHAT-IF: Would enable organization-level Advanced Security settings" "Yellow"
        return
    }
    
    Write-ColorLog "Configuring organization-level Advanced Security settings..." "Cyan"
    
    # Enable Advanced Security at org level
    Write-ColorLog "  → Enabling organization Advanced Security..." "Blue"
    $orgSecurityPayload = @{
        security_and_analysis = @{
            advanced_security_enabled_for_new_repositories = $true
            secret_scanning_enabled_for_new_repositories = $true
            secret_scanning_push_protection_enabled_for_new_repositories = $true
            dependency_graph_enabled_for_new_repositories = $true
            secret_scanning_validity_checks_enabled = $true
            secret_scanning_non_provider_patterns_enabled = $true
            secret_scanning_ai_detection_enabled = $true
            code_security_enabled_for_new_repositories = $true
            code_scanning_default_setup_enabled_for_new_repositories = $true
        }
    } | ConvertTo-Json -Depth 3
    
    $result = $orgSecurityPayload | gh api orgs/$Organization -X PATCH --input - 2>&1
    if ($LASTEXITCODE -eq 0) {
        Write-ColorLog "  ✓ Organization-level Advanced Security configured" "Green"
    } else {
        Write-ColorLog "  ⚠ Organization settings: $($result -replace '\n', ' ')" "Yellow"
    }
    
    # Try specific organization secret scanning endpoints
    Write-ColorLog "  → Configuring secret scanning organization policies..." "Blue"
    
    # Enable secret scanning for organization
    gh api orgs/$Organization/secret-scanning -X PUT 2>&1 | Out-Null
    Write-ColorLog "  • Secret scanning policy updated" "Blue"
    
    # Enable push protection for organization  
    gh api orgs/$Organization/secret-scanning/push-protection -X PUT 2>&1 | Out-Null
    Write-ColorLog "  • Push protection policy updated" "Blue"
}

# Function to enable Advanced Security for a repository with all features
function Enable-RepoAdvancedSecurity {
    param([string]$RepoName, [string]$Organization)
    
    $fullRepoName = "$Organization/$RepoName"
    Write-ColorLog "`nProcessing: $fullRepoName" "Cyan"
    
    if ($WhatIf) {
        Write-ColorLog "  WHAT-IF: Would enable all Advanced Security features" "Yellow"
        return $true
    }
    
    try {
        # Check if repository exists
        $repoInfo = gh api repos/$fullRepoName --jq '.name,.private,.security_and_analysis' 2>$null
        if ($LASTEXITCODE -ne 0) {
            Write-ColorLog "  ✗ Repository not accessible" "Red"
            return $false
        }
        
        Write-ColorLog "  ✓ Repository accessible" "Green"
        
        # Method 1: Enable all features in one comprehensive call
        Write-ColorLog "  → Enabling comprehensive Advanced Security..." "Blue"
        $fullSecurityPayload = @{
            security_and_analysis = @{
                advanced_security = @{ status = "enabled" }
                secret_scanning = @{ status = "enabled" }
                secret_scanning_push_protection = @{ status = "enabled" }
                dependency_graph = @{ status = "enabled" }
            }
        } | ConvertTo-Json -Depth 3
        
        $result1 = $fullSecurityPayload | gh api repos/$fullRepoName -X PATCH --input - 2>&1
        if ($LASTEXITCODE -eq 0) {
            Write-ColorLog "  ✓ Core Advanced Security features enabled" "Green"
        } else {
            Write-ColorLog "  ⚠ Core features: $($result1 -replace '\n', ' ')" "Yellow"
        }
        
        # Method 1.5: Enable Code Security specifically
        Write-ColorLog "  → Enabling Code Security..." "Blue"
        $codeSecurityResult = gh api repos/$fullRepoName/code-security -X PUT 2>&1
        if ($LASTEXITCODE -eq 0) {
            Write-ColorLog "  ✓ Code Security enabled via dedicated endpoint" "Green"
        } else {
            # Try alternative approach via security_and_analysis
            $codeSecurityPayload = @{
                security_and_analysis = @{
                    code_security = @{ status = "enabled" }
                }
            } | ConvertTo-Json -Depth 3
            
            $codeSecurityResult2 = $codeSecurityPayload | gh api repos/$fullRepoName -X PATCH --input - 2>&1
            if ($LASTEXITCODE -eq 0) {
                Write-ColorLog "  ✓ Code Security enabled via security_and_analysis" "Green"
            } else {
                Write-ColorLog "  ⚠ Code Security: $($codeSecurityResult2 -replace '\n', ' ')" "Yellow"
            }
        }
        
        # Method 2: Use secret-scanning specific endpoints
        Write-ColorLog "  → Configuring secret scanning features..." "Blue"
        
        # Enable secret scanning via dedicated endpoint
        $result2 = gh api repos/$fullRepoName/secret-scanning -X PUT 2>&1
        if ($LASTEXITCODE -eq 0) {
            Write-ColorLog "  ✓ Secret scanning enabled via dedicated endpoint" "Green"
        } else {
            Write-ColorLog "  ⚠ Secret scanning endpoint: $($result2 -replace '\n', ' ')" "Yellow"
        }
        
        # Enable push protection via dedicated endpoint
        $result3 = gh api repos/$fullRepoName/secret-scanning/push-protection -X PUT 2>&1
        if ($LASTEXITCODE -eq 0) {
            Write-ColorLog "  ✓ Push protection enabled via dedicated endpoint" "Green"
        } else {
            Write-ColorLog "  ⚠ Push protection endpoint: $($result3 -replace '\n', ' ')" "Yellow"
        }
        
        # Force enable all secret scanning features with a comprehensive API call
        Write-ColorLog "  → Force enabling all secret scanning features..." "Blue"
        $allSecretFeaturesPayload = @{
            security_and_analysis = @{
                secret_scanning = @{ status = "enabled" }
                secret_scanning_push_protection = @{ status = "enabled" }
                secret_scanning_validity_checks = @{ status = "enabled" }
                secret_scanning_non_provider_patterns = @{ status = "enabled" }
                secret_scanning_ai_detection = @{ status = "enabled" }
            }
        } | ConvertTo-Json -Depth 3
        
        $secretResult = $allSecretFeaturesPayload | gh api repos/$fullRepoName -X PATCH --input - 2>&1
        if ($LASTEXITCODE -eq 0) {
            Write-ColorLog "  ✓ All secret scanning features force-enabled" "Green"
        } else {
            Write-ColorLog "  ⚠ Secret features force-enable: $($secretResult -replace '\n', ' ')" "Yellow"
        }
        
        # Method 3: Try beta/preview endpoints for advanced features
        Write-ColorLog "  → Attempting advanced secret scanning features..." "Blue"
        
        # Try to enable validity checks
        gh api repos/$fullRepoName/secret-scanning/validity-checks -X PUT -f enabled=true 2>$null
        # Try to enable non-provider patterns  
        gh api repos/$fullRepoName/secret-scanning/non-provider-patterns -X PUT -f enabled=true 2>$null
        # Try to enable AI detection
        gh api repos/$fullRepoName/secret-scanning/ai-detection -X PUT -f enabled=true 2>$null
        
        # Method 4: Replace default CodeQL setup with custom runner
        Write-ColorLog "  → Configuring CodeQL to use custom self-hosted runner..." "Blue"
        try {
            # Check if default branch exists and get it
            $defaultBranch = gh api repos/$fullRepoName --jq '.default_branch' 2>$null
            if ($defaultBranch) {
                Write-ColorLog "  • Default branch: $defaultBranch" "Blue"
                
                # Step 1: Disable any existing default setup first
                Write-ColorLog "  • Disabling default CodeQL setup..." "Blue"
                $disableDefault = @{
                    state = "not-configured"
                } | ConvertTo-Json -Depth 1
                
                $disableResult = $disableDefault | gh api repos/$fullRepoName/code-scanning/default-setup -X PATCH --input - 2>&1
                if ($LASTEXITCODE -eq 0) {
                    Write-ColorLog "  ✓ Default setup disabled" "Green"
                } else {
                    Write-ColorLog "  ℹ Default setup disable: $($disableResult -replace '\n', ' ')" "Blue"
                }
                
                # Step 2: Create custom CodeQL workflow with self-hosted runner
                Write-ColorLog "  • Creating CodeQL workflow with custom self-hosted runner..." "Blue"

               $codeQLWorkflow = @{
                   name = "CodeQL"
                   on = @{
                       push = @{
                           branches = @("master")
                       }
                   }
                   jobs = @{
                       build = @{
                           runs-on = "self-hosted-linux"
                           steps = @(
                               @{
                                   name = "Checkout"
                                   uses = "actions/checkout@v2"
                               },
                               @{
                                   name = "Set up JDK 11"
                                   uses = "actions/setup-java@v1"
                                   with = @{
                                       java-version = "11"
                                   }
                               },
                               @{
                                   name = "Run CodeQL"
                                   uses = "github/codeql-action/analyze@v1"
                                   with = @{
                                       category = "security"
                                   }
                               }
                           )
                       }
                   }
               } | ConvertTo-Json -Depth 5

               $workflowResult = $codeQLWorkflow | gh api repos/$fullRepoName/actions/workflows -X POST --input - 2>&1
               if ($LASTEXITCODE -eq 0) {
                   Write-ColorLog "  ✓ CodeQL workflow created" "Green"
               } else {
                   Write-ColorLog "  ⚠ CodeQL workflow creation failed: $($workflowResult -replace '\n', ' ')" "Yellow"
               }
           }
       } catch {
           Write-ColorLog "  ⚠ CodeQL configuration error: $($_.Exception.Message)" "Yellow"
       }

       # Enable Dependabot alerts
        Write-ColorLog "  → Enabling Dependabot alerts..." "Blue"
        $result4 = gh api repos/$fullRepoName/vulnerability-alerts -X PUT 2>&1
        if ($LASTEXITCODE -eq 0) {
            Write-ColorLog "  ✓ Dependabot alerts enabled" "Green"
        }
        
        # Verify final configuration
        Write-ColorLog "  → Verifying configuration..." "Blue"
        $finalConfig = gh api repos/$fullRepoName --jq '.security_and_analysis' 2>$null
        if ($finalConfig) {
            Write-ColorLog "  ✓ Final configuration: $finalConfig" "Cyan"
        }
        
        return $true
        
    } catch {
        Write-ColorLog "  ✗ Error: $($_.Exception.Message)" "Red"
        return $false
    }
}

# Main execution
Write-ColorLog "GitHub Advanced Security Complete Enablement" "Cyan"
Write-ColorLog "=============================================" "Cyan"

# Enable organization-level settings first
if ($EnableOrgLevelSettings) {
    Enable-OrgAdvancedSecurity -Organization $GitHubOrganization
}

# Process repositories
$successCount = 0
$errorCount = 0

foreach ($repoName in $repositories) {
    if ([string]::IsNullOrWhiteSpace($repoName)) { continue }
    
    if (Enable-RepoAdvancedSecurity -RepoName $repoName -Organization $GitHubOrganization) {
        $successCount++
    } else {
        $errorCount++
    }
}

# Summary
Write-ColorLog "`n=============================================" "Cyan"
Write-ColorLog "SUMMARY" "Cyan"
Write-ColorLog "=============================================" "Cyan"
Write-ColorLog "Total repositories: $($repositories.Count)" "White"
Write-ColorLog "Successfully processed: $successCount" "Green"
Write-ColorLog "Failed: $errorCount" "Red"

if ($WhatIf) {
    Write-ColorLog "`nThis was a dry run. Remove -WhatIf to execute changes." "Yellow"
}

Write-ColorLog "`nScript completed!" "Green"
