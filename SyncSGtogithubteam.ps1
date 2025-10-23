<#
.SYNOPSIS
    Synchronizes Azure Active Directory distribution groups with GitHub teams
.DESCRIPTION
    This script reads members from Azure AD distribution lists/security groups and adds them
    to corresponding GitHub teams in an Enterprise Managed Users (EMU) organization. It handles
    nested distribution lists and converts email addresses to GitHub EMU usernames. Requires
    Azure CLI (az) to be installed and authenticated.
.PARAMETER GitHubToken
    Personal Access Token for GitHub with team management permissions
.PARAMETER GitHubOrganization
    The GitHub organization where teams are managed
.PARAMETER EmailDomain
    The email domain to replace (default: @company.com)
.PARAMETER GitHubSuffix
    The GitHub username suffix to use (default: _company)
.NOTES
    - Requires Azure CLI (az) to be installed and logged in
    - Requires appropriate permissions in Azure AD to read group memberships
    - GitHub token must have team management permissions
    - Designed for GitHub EMU organizations where usernames follow email-based naming convention
.EXAMPLE
    .\SyncSGtogithubteam.ps1 -GitHubToken "ghp_xxxx" -GitHubOrganization "my-org" -EmailDomain "@mycompany.com" -GitHubSuffix "_mycompany"
#>

param(
    [Parameter(Mandatory = $true)]
    [string]$GitHubToken,
    
    [Parameter(Mandatory = $true)]
    [string]$GitHubOrganization,
    
    [Parameter(Mandatory = $false)]
    [string]$EmailDomain = "@company.com",
    
    [Parameter(Mandatory = $false)]
    [string]$GitHubSuffix = "_company"
)

az login

# Define mapping between distribution lists and GitHub teams
$teamMapping = @(   
    @{
        DistributionGroup = "your-distribution-group"
        GitHubTeam = "your-github-team"
    }
)

# Function to add a user to a GitHub team
function Add-GitHubUserToTeam {
    param (
        [string]$username,
        [string]$team_slug
    )

    $url = "https://api.github.com/orgs/$GitHubOrganization/teams/$team_slug/memberships/$username"
    $headers = @{
        Authorization = "token $GitHubToken"
        Accept = "application/vnd.github.v3+json"
    }
    $body = @{
        role = "member"
    } | ConvertTo-Json

    try {
        $response = Invoke-RestMethod -Uri $url -Method PUT -Headers $headers -Body $body
        Write-Output "Successfully added $username to team $team_slug."
    } catch {
        Write-Output "---> Failed to add $username to team $team_slug."
    }
}

# Process each mapping
foreach ($mapping in $teamMapping) {
    Write-Host "`nProcessing distribution group: $($mapping.DistributionGroup) -> GitHub team: $($mapping.GitHubTeam)" -BackgroundColor Green
    
    try {
        $members = az ad group member list --group $mapping.DistributionGroup --output json | ConvertFrom-Json
        $users   = $members | Where-Object { $_.mail } | Select-Object -ExpandProperty mail
                 
        Write-Host "Found $($users.Count) users in distribution group $($mapping.DistributionGroup)" -BackgroundColor Yellow
        
        # Add each user to the corresponding GitHub team
        foreach ($user in $users) {
            # If user is also a dl, bring the dl's members
            if ($user.Contains("dl-") -or $user.Contains("DL-")) {
                $groupName = $user.Split("@")[0]
                write-host "Processing internal group $groupName"
                $dlMembers = az ad group member list --group $groupName --output json | ConvertFrom-Json | Where-Object { $_.mail } | Select-Object -ExpandProperty mail                
                foreach ($dlUser in $dlMembers) {
                    # Convert email to GitHub username (assuming EMU format)
                    $emu = $dlUser -replace $EmailDomain, $GitHubSuffix
                    Add-GitHubUserToTeam -username $emu -team_slug $mapping.GitHubTeam
                }
            }
            else {
                # Convert email to GitHub username (assuming EMU format)
                $emu = $user -replace $EmailDomain, $GitHubSuffix
                Add-GitHubUserToTeam -username $emu -team_slug $mapping.GitHubTeam
            }

        }
    } catch {
        Write-Output "Error processing group $($mapping.DistributionGroup): $_"
    }
}
Write-Output "Processing complete."