# Repository Migration Tools

A comprehensive collection of PowerShell scripts for migrating repositories between different source control platforms (Bitbucket Server, Azure DevOps, GitHub) to GitHub. These tools automate the migration process while preserving repository history, branches, tags, and applying organizational policies.

## Use Case

This repository is designed for organizations that need to:
- Migrate repositories from Bitbucket Server to GitHub
- Migrate repositories from Azure DevOps to GitHub  
- Migrate repositories between GitHub organizations
- Apply GitHub rulesets and security policies at scale
- Audit and track migration progress
- Handle large files using Git LFS during migration

## Prerequisites

- PowerShell 5.1 or later
- Git installed and configured
- GitHub CLI (`gh`) for certain operations
- Git LFS (for repositories with large files)
- Azure CLI (`az`) for Azure DevOps migrations
- Appropriate access tokens for source and destination platforms

## Scripts Overview

### Migration Scripts

#### `MigrateBBtoGH.ps1`
Migrates all repositories from a Bitbucket Server project to a GitHub organization. Supports:
- Bulk migration of entire projects
- Automatic GitHub repository creation
- Ruleset application
- Mirror cloning to preserve all branches and tags

**Usage:**
```powershell
.\MigrateBBtoGH.ps1 -BitbucketUrl "https://bitbucket.company.com" -BitbucketProject "PROJ" -GitHubOrganization "my-org" -BitbucketToken "token" -GitHubToken "token"
```

#### `MigrateSingleBBtoGH.ps1`
Migrates a single repository from Bitbucket Server to GitHub with advanced features:
- Git LFS support for large files
- Custom repository naming
- Project prefix handling
- Detailed migration logging

**Usage:**
```powershell
.\MigrateSingleBBtoGH.ps1 -BitbucketUrl "https://bitbucket.company.com" -BitbucketProject "PROJ" -BitbucketRepository "my-repo" -GitHubOrganization "my-org" -BitbucketToken "token" -GitHubToken "token"
```

#### `MigrateADOtoGH.ps1`
Migrates repositories from Azure DevOps to GitHub with options for:
- Specific repository selection or full project migration
- Large file handling (Skip, ConvertToLFS, WarnAndContinue)
- Git LFS integration
- Comprehensive error handling

**Usage:**
```powershell
.\MigrateADOtoGH.ps1 -AzureDevOpsOrganization "myorg" -AzureDevOpsProject "MyProject" -GitHubOrganization "my-org" -AzureDevOpsToken "token" -GitHubToken "token"
```

#### `MigrateGHtoGH.ps1`
Migrates repositories between GitHub organizations. Useful for:
- Organization restructuring
- Moving repositories to GitHub Enterprise
- Cross-organization repository transfers

**Usage:**
```powershell
.\MigrateGHtoGH.ps1 -SourceGitHubOrganization "source-org" -DestinationGitHubOrganization "dest-org" -SourceGitHubToken "token" -DestinationGitHubToken "token"
```

### Audit and Management Scripts

#### `Check-UnmigratedRepositories.ps1`
Audits Bitbucket repositories against GitHub to identify unmigrated repositories:
- Scans all projects or specific filtered projects
- Generates detailed CSV reports
- Calculates migration completion rates
- Filters out archived projects

**Usage:**
```powershell
.\Check-UnmigratedRepositories.ps1 -BitbucketUrl "https://bitbucket.company.com" -GitHubOrganization "my-org" -BitbucketToken "token" -GitHubToken "token"
```

#### `Run-MigrationForUnmigrated.ps1`
Automates migration of all unmigrated repositories found by the check script:
- Reads unmigrated repositories from CSV
- Executes single repository migration for each
- Supports dry-run mode
- Interactive confirmation options
- Progress tracking and summary reporting

**Usage:**
```powershell
.\Run-MigrationForUnmigrated.ps1 -UseExistingCsv "unmigrated-repositories.csv"
```

#### `List-EmptyRepositories.ps1`
Identifies empty repositories (no commits or content) in GitHub:
- Checks repository size and contents
- Generates reports for cleanup
- Helps identify failed migrations

**Usage:**
```powershell
.\List-EmptyRepositories.ps1 -CsvFilePath "allrepos.csv" -GitHubOrganization "my-org" -GitHubToken "token"
```

#### `List-NonMasterDefaultBranch.ps1`
Audits repositories to find those using non-"master" default branches:
- Useful for standardization efforts
- Generates detailed reports with branch names
- Shows branch distribution statistics

**Usage:**
```powershell
.\List-NonMasterDefaultBranch.ps1 -CsvFilePath "allrepos.csv" -GitHubOrganization "my-org" -GitHubToken "token"
```

#### `ListAllReposFromAllProjects.ps1`
Exports all repositories from all Bitbucket projects to CSV:
- Discovers all projects automatically
- Handles pagination for large instances
- Generates repository inventory
- Filters out archived projects

**Usage:**
```powershell
.\ListAllReposFromAllProjects.ps1 -BitbucketUrl "https://bitbucket.company.com" -BitbucketToken "token"
```

#### `Migrate-EmptyRepositories.ps1`
Batch migration tool specifically for empty repositories:
- Reads from empty repository report
- Parses project/repository from naming convention
- Handles migration errors gracefully
- Tracks success/failure rates

**Usage:**
```powershell
.\Migrate-EmptyRepositories.ps1 -EmptyRepositoriesCsvPath "empty.csv" -MigrationScriptPath ".\MigrateSingleBBtoGH.ps1" -BitbucketUrl "https://bitbucket.company.com" -GitHubOrganization "my-org" -BitbucketToken "token" -GitHubToken "token"
```

### Security and Compliance Scripts

#### `Enable-GitHubAdvancedSecurity-Ultimate.ps1`
Enables comprehensive GitHub Advanced Security features:
- Advanced Security scanning
- Secret scanning with push protection
- CodeQL code scanning with custom runners
- Dependabot alerts
- AI-powered secret detection
- Validity checks for secrets

**Usage:**
```powershell
.\Enable-GitHubAdvancedSecurity-Ultimate.ps1 -CsvFilePath "repos.csv" -GitHubOrganization "my-org"
```

#### `ListSecretsFromAllRepos.ps1`
Scans repositories for exposed secrets using GitHub secret scanning:
- Retrieves all secret scanning alerts
- Supports filtering by state (open, resolved, all)
- Exports detailed location information
- Tracks secret types and remediation

**Usage:**
```powershell
.\ListSecretsFromAllRepos.ps1 -CsvFilePath "repos.csv" -GitHubOrganization "my-org" -GitHubToken "token" -OutputPath "secrets.csv"
```

#### `Reapply-Rulesets.ps1`
Reapplies GitHub repository rulesets from a JSON template:
- Reads ruleset configuration from `SN.json`
- Removes old rulesets before applying new ones
- Batch processing with progress tracking
- Skips archived repositories

**Usage:**
```powershell
.\Reapply-Rulesets.ps1 -CsvFilePath "repos.csv" -GitHubOrganization "my-org" -GitHubToken "token"
```

#### `remove-rulesets.ps1`
Removes all rulesets from repositories with a specific prefix:
- Supports dry-run mode for safety
- Filters by repository name prefix
- Uses GitHub CLI for operations
- Detailed logging and progress reporting

**Usage:**
```powershell
.\remove-rulesets.ps1 -Organization "my-org" -RepositoryPrefix "TMP" -DryRun
```

### Team Management Scripts

#### `add-repos-to-team.ps1`
Adds repositories from a CSV file to a GitHub team with specified permissions:
- Configurable permission levels (pull, triage, push, maintain, admin)
- Validates team and repository existence
- Bulk team assignment
- Rate limiting protection

**Usage:**
```powershell
.\add-repos-to-team.ps1 -CsvFilePath "repos.csv" -GitHubOrganization "my-org" -GitHubToken "token" -TeamName "developers" -Permission "push"
```

#### `SyncSGtogithubteam.ps1`
Synchronizes Azure AD distribution groups with GitHub teams:
- Reads members from Azure AD groups
- Handles nested distribution lists
- Converts email addresses to GitHub EMU usernames
- Requires Azure CLI authentication

**Usage:**
```powershell
.\SyncSGtogithubteam.ps1 -GitHubToken "token" -GitHubOrganization "my-org" -EmailDomain "@mycompany.com" -GitHubSuffix "_mycompany"
```

## Configuration Files

### `SN.json`
GitHub ruleset template defining branch protection rules:
- Pull request requirements
- Code scanning requirements
- Copilot code review settings
- Branch deletion protection
- Non-fast-forward protection

### `allrepos.csv`
Sample CSV file format for repository lists:
```csv
"repository-name-1"
"repository-name-2"
```

### `unmigrated-repositories.csv`
Output from `Check-UnmigratedRepositories.ps1` containing:
- ProjectKey
- ProjectName
- RepositoryName
- ExpectedGitHubName
- BitbucketUrl
- CreatedDate
- UpdatedDate

## Common Workflows

### Complete Migration Workflow
1. List all Bitbucket repositories: `ListAllReposFromAllProjects.ps1`
2. Check migration status: `Check-UnmigratedRepositories.ps1`
3. Migrate unmigrated repositories: `Run-MigrationForUnmigrated.ps1`
4. Apply security policies: `Enable-GitHubAdvancedSecurity-Ultimate.ps1`
5. Apply rulesets: `Reapply-Rulesets.ps1`
6. Scan for secrets: `ListSecretsFromAllRepos.ps1`

### Repository Cleanup Workflow
1. Identify empty repositories: `List-EmptyRepositories.ps1`
2. Identify non-standard branches: `List-NonMasterDefaultBranch.ps1`
3. Remove temporary rulesets: `remove-rulesets.ps1`

### Team Setup Workflow
1. Sync AD groups to GitHub teams: `SyncSGtogithubteam.ps1`
2. Add repositories to teams: `add-repos-to-team.ps1`

## Best Practices

1. **Always test with dry-run mode** when available before executing destructive operations
2. **Use separate tokens** for source and destination platforms
3. **Monitor rate limits** - scripts include delays to avoid API throttling
4. **Review logs** - each script generates detailed logs for troubleshooting
5. **Backup rulesets** - save current configurations before reapplying
6. **Handle large files** - use Git LFS options when migrating repositories with files >100MB
7. **Test with small batches** before running full migrations
8. **Keep tokens secure** - never commit tokens to version control

## Troubleshooting

### Common Issues

**Git LFS failures:**
- Ensure Git LFS is installed: `git lfs version`
- Install from: https://git-lfs.github.com/

**Authentication failures:**
- Verify tokens have appropriate scopes
- Check token expiration dates
- Ensure GitHub CLI is authenticated: `gh auth status`

**Rate limiting:**
- Increase delays between API calls
- Use authenticated requests
- Check rate limit status: `gh api rate_limit`

**Migration failures:**
- Check network connectivity
- Verify repository exists in source
- Ensure sufficient permissions
- Review migration log files

## Security Considerations

- Store tokens in environment variables or secure vaults
- Use tokens with minimal required permissions
- Regularly rotate access tokens
- Review audit logs after migrations
- Scan for exposed secrets after migration
- Apply security policies immediately after migration

## Contributing

When adding new scripts:
- Follow PowerShell best practices
- Include comprehensive help documentation
- Add error handling and logging
- Support dry-run mode for destructive operations
- Include usage examples

## License

This repository contains tools for internal organizational use. Ensure compliance with your organization's policies and applicable platform terms of service.
