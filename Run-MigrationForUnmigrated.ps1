#Requires -Version 5.1

<#
.SYNOPSIS
    Runs MigrateSingleBBtoGH.ps1 for each unmigrated repository found by Check-UnmigratedRepositories.ps1
.DESCRIPTION
    This script first runs the unmigrated check, then automatically executes the single repository 
    migration script for each repository that needs to be migrated.
.PARAMETER ProjectFilter
    Optional filter for specific projects (comma-separated list)
.PARAMETER DryRun
    If true, only shows what would be migrated without actually migrating (default: false)
.PARAMETER MaxConcurrent
    Maximum number of repositories to migrate at once (default: 1 for sequential)
.PARAMETER ConfirmEach
    If true, asks for confirmation before migrating each repository (default: false)
.PARAMETER UseExistingCsv
    Path to existing CSV file from Check-UnmigratedRepositories.ps1 (optional)
.EXAMPLE
    .\Run-MigrationForUnmigrated.ps1
.EXAMPLE
    .\Run-MigrationForUnmigrated.ps1 -ProjectFilter "PROJ1,PROJ2" -DryRun $true
.EXAMPLE
    .\Run-MigrationForUnmigrated.ps1 -ConfirmEach $true
.EXAMPLE
    .\Run-MigrationForUnmigrated.ps1 -UseExistingCsv "unmigrated-repositories.csv"
#>

param(
    [Parameter(Mandatory = $false)]
    [string]$ProjectFilter = "",
    
    [Parameter(Mandatory = $false)]
    [bool]$DryRun = $false,
    
    [Parameter(Mandatory = $false)]
    [int]$MaxConcurrent = 1,
    
    [Parameter(Mandatory = $false)]
    [bool]$ConfirmEach = $false,
    
    [Parameter(Mandatory = $false)]
    [string]$UseExistingCsv = ""
)

# Check if required scripts exist
$checkScript = ".\Check-UnmigratedRepositories.ps1"
$migrateScript = ".\MigrateSingleBBtoGH.ps1"

if (-not (Test-Path $checkScript)) {
    Write-Host "❌ Check-UnmigratedRepositories.ps1 not found in current directory" -ForegroundColor Red
    exit 1
}

if (-not (Test-Path $migrateScript)) {
    Write-Host "❌ MigrateSingleBBtoGH.ps1 not found in current directory" -ForegroundColor Red
    exit 1
}

# Check if we should use an existing CSV file
if ($UseExistingCsv -and $UseExistingCsv.Trim() -ne "") {
    if (-not (Test-Path $UseExistingCsv)) {
        Write-Host "❌ Specified CSV file not found: $UseExistingCsv" -ForegroundColor Red
        exit 1
    }
    
    Write-Host "� Using existing CSV file: $UseExistingCsv" -ForegroundColor Cyan
    $outputFile = $UseExistingCsv
    $useExistingFile = $true
} else {
    if (-not (Test-Path $checkScript)) {
        Write-Host "❌ Check-UnmigratedRepositories.ps1 not found in current directory" -ForegroundColor Red
        exit 1
    }
    $useExistingFile = $false
}

if (-not $useExistingFile) {
    Write-Host "�🔍 Step 1: Finding unmigrated repositories..." -ForegroundColor Cyan
}

# Build arguments for the check script
$checkArgs = @()
if ($ProjectFilter -and $ProjectFilter.Trim() -ne "") {
    $checkArgs += "-ProjectFilter"
    $checkArgs += $ProjectFilter
}

# Run the unmigrated check script and capture CSV output (only if not using existing CSV)
if (-not $useExistingFile) {
    $outputFile = "temp-unmigrated-$(Get-Date -Format 'yyyyMMdd-HHmmss').csv"
    $checkArgs += "-OutputFile"
    $checkArgs += $outputFile

    Write-Host "Executing: .$checkScript $($checkArgs -join ' ')" -ForegroundColor Gray

    # Execute the check script
    & $checkScript @checkArgs
    
    if (-not (Test-Path $outputFile)) {
        Write-Host "✅ No unmigrated repositories found!" -ForegroundColor Green
        exit 0
    }
} else {
    Write-Host "📄 Reading repositories from existing CSV file..." -ForegroundColor Cyan
}

# Execute the check script or read existing CSV
try {
    # Read the CSV results
    $unmigratedRepos = Import-Csv -Path $outputFile
    
    # Apply project filter to existing CSV if specified
    if ($ProjectFilter -and $ProjectFilter.Trim() -ne "" -and $useExistingFile) {
        $filterList = $ProjectFilter.Split(',') | ForEach-Object { $_.Trim().ToUpper() }
        $originalCount = $unmigratedRepos.Count
        $unmigratedRepos = $unmigratedRepos | Where-Object { $filterList -contains $_.ProjectKey.ToUpper() }
        Write-Host "📌 Applied project filter: $($originalCount) → $($unmigratedRepos.Count) repositories" -ForegroundColor Yellow
    }
    
    if ($unmigratedRepos.Count -eq 0) {
        Write-Host "✅ No unmigrated repositories found!" -ForegroundColor Green
        if (-not $useExistingFile) {
            Remove-Item $outputFile -Force
        }
        exit 0
    }    Write-Host ""
    Write-Host "📋 Found $($unmigratedRepos.Count) repositories to migrate:" -ForegroundColor Yellow
    foreach ($repo in $unmigratedRepos) {
        Write-Host "  • $($repo.ProjectKey)/$($repo.RepositoryName) → $($repo.ExpectedGitHubName)" -ForegroundColor White
    }
    Write-Host ""
    
    if ($DryRun) {
        Write-Host "🔍 DRY RUN MODE: No actual migrations will be performed" -ForegroundColor Yellow
        Write-Host ""
    }
    
    # Ask for overall confirmation unless it's a dry run
    if (-not $DryRun) {
        $confirmation = Read-Host "🚀 Proceed with migration of $($unmigratedRepos.Count) repositories? (y/N)"
        if ($confirmation -ne "y" -and $confirmation -ne "Y") {
            Write-Host "❌ Migration cancelled by user" -ForegroundColor Red
            Remove-Item $outputFile -Force
            exit 0
        }
        Write-Host ""
    }
    
    Write-Host "🔄 Step 2: Migrating repositories..." -ForegroundColor Cyan
    
    $successCount = 0
    $failureCount = 0
    $skippedCount = 0
    $startTime = Get-Date
    
    # Process each repository
    for ($i = 0; $i -lt $unmigratedRepos.Count; $i++) {
        $repo = $unmigratedRepos[$i]
        $current = $i + 1
        $total = $unmigratedRepos.Count
        
        Write-Host ""
        Write-Host "[$current/$total] Processing: $($repo.ProjectKey)/$($repo.RepositoryName)" -ForegroundColor Cyan
        
        # Ask for individual confirmation if requested
        if ($ConfirmEach -and -not $DryRun) {
            $repoConfirmation = Read-Host "   Migrate this repository? (y/N/s=skip all remaining)"
            if ($repoConfirmation -eq "s" -or $repoConfirmation -eq "S") {
                Write-Host "   ⏭️ Skipping all remaining repositories" -ForegroundColor Yellow
                $skippedCount += ($unmigratedRepos.Count - $i)
                break
            } elseif ($repoConfirmation -ne "y" -and $repoConfirmation -ne "Y") {
                Write-Host "   ⏭️ Skipping $($repo.ProjectKey)/$($repo.RepositoryName)" -ForegroundColor Yellow
                $skippedCount++
                continue
            }
        }
        
        if ($DryRun) {
            Write-Host "   🔍 DRY RUN: Would migrate $($repo.ProjectKey)/$($repo.RepositoryName)" -ForegroundColor Yellow
            $skippedCount++
            continue
        }
        
        # Build migration arguments
        $migrateArgs = @{
            BitbucketProject = $repo.ProjectKey
            BitbucketRepository = $repo.RepositoryName
            GitHubRepositoryName = $repo.ExpectedGitHubName
            IncludeProjectPrefix = $false
            LogFile = "migration-$($repo.ProjectKey)-$($repo.RepositoryName)-$(Get-Date -Format 'yyyyMMdd-HHmmss').log"
        }
        
        Write-Host "   🔄 Executing migration..." -ForegroundColor Gray
        
        try {
            # Execute the migration script using & operator with splatting
            $scriptPath = ".\$migrateScript"
            & $scriptPath @migrateArgs
            
            # Check if the migration was successful by looking at $LASTEXITCODE
            if ($LASTEXITCODE -eq 0) {
                Write-Host "   ✅ Successfully migrated: $($repo.ExpectedGitHubName)" -ForegroundColor Green
                $successCount++
            } else {
                Write-Host "   ❌ Migration failed (Exit Code: $LASTEXITCODE)" -ForegroundColor Red
                $failureCount++
            }
        }
        catch {
            Write-Host "   ❌ Migration failed: $($_.Exception.Message)" -ForegroundColor Red
            $failureCount++
        }
        
        # Show progress
        $remaining = $total - $current
        if ($remaining -gt 0) {
            Write-Host "   📊 Progress: $current/$total completed, $remaining remaining" -ForegroundColor Gray
        }
    }
    
    # Final summary
    $endTime = Get-Date
    $duration = $endTime - $startTime
    
    Write-Host ""
    Write-Host "📊 MIGRATION SUMMARY" -ForegroundColor Magenta
    Write-Host "=" * 50 -ForegroundColor Gray
    Write-Host "Total Repositories: $($unmigratedRepos.Count)" -ForegroundColor White
    Write-Host "✅ Successful: $successCount" -ForegroundColor Green
    Write-Host "❌ Failed: $failureCount" -ForegroundColor Red
    Write-Host "⏭️ Skipped: $skippedCount" -ForegroundColor Yellow
    Write-Host "⏱️ Duration: $($duration.ToString('hh\:mm\:ss'))" -ForegroundColor White
    
    if ($successCount -gt 0 -and -not $DryRun) {
        $successRate = [math]::Round(($successCount / ($successCount + $failureCount)) * 100, 1)
        Write-Host "📈 Success Rate: $successRate%" -ForegroundColor $(if ($successRate -gt 80) { "Green" } elseif ($successRate -gt 50) { "Yellow" } else { "Red" })
    }
    
    Write-Host ""
    
    if ($failureCount -gt 0) {
        Write-Host "❗ Check individual migration log files for details on failed migrations" -ForegroundColor Yellow
    }
    
    if ($successCount -gt 0 -and -not $DryRun) {
        Write-Host "🎉 Migration completed! $successCount repositories successfully migrated to GitHub" -ForegroundColor Green
    }
    
}
catch {
    Write-Host "❌ Error running unmigrated check: $($_.Exception.Message)" -ForegroundColor Red
    exit 1
}
finally {
    # Clean up temporary CSV file (only if we created it)
    if (-not $useExistingFile -and (Test-Path $outputFile)) {
        Remove-Item $outputFile -Force
    }
}

Write-Host ""
