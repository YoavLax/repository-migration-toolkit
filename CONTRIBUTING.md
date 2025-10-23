# Contributing to Repository Migration Tools

Thank you for your interest in contributing to this project! We welcome contributions from the community.

## How to Contribute

### Reporting Issues
- Use the GitHub issue tracker to report bugs
- Include detailed steps to reproduce the issue
- Provide your PowerShell version and operating system
- Include relevant log files or error messages

### Suggesting Features
- Open an issue to discuss new features before implementing
- Explain the use case and benefits
- Consider backward compatibility

### Code Contributions

#### Before You Start
1. Fork the repository
2. Create a feature branch from `main`
3. Ensure you have PowerShell 5.1+ installed

#### Coding Standards
- Follow PowerShell best practices
- Include comprehensive help documentation using PowerShell comment-based help
- Add error handling and logging
- Support dry-run mode for destructive operations
- Include usage examples in help

#### PowerShell Style Guide
- Use approved PowerShell verbs
- Use PascalCase for function names
- Use camelCase for parameter names
- Include parameter validation
- Use Write-Progress for long-running operations
- Include verbose output using Write-Verbose

#### Testing
- Test scripts with different scenarios
- Verify error handling works correctly
- Test with rate limiting
- Validate dry-run mode functionality

#### Documentation
- Update README.md for new scripts
- Include parameter descriptions
- Add usage examples
- Document any prerequisites

### Pull Request Process

1. Ensure all tests pass
2. Update documentation as needed
3. Add your changes to the changelog section in README.md
4. Request review from maintainers

#### Pull Request Requirements
- [ ] Code follows PowerShell best practices
- [ ] Includes comprehensive help documentation
- [ ] Includes error handling
- [ ] Supports dry-run mode (if applicable)
- [ ] Documentation is updated
- [ ] No hardcoded credentials or sensitive information

## Development Setup

1. Clone your fork
2. Install required tools:
   - PowerShell 5.1+
   - Git
   - GitHub CLI (for testing)
   - Azure CLI (for Azure DevOps scripts)

3. Set up test environment:
   - Create test repositories
   - Generate test tokens with minimal permissions
   - Use test organizations/projects

## Code of Conduct

### Our Standards
- Be respectful and inclusive
- Focus on what's best for the community
- Show empathy towards other community members
- Be constructive in feedback

### Unacceptable Behavior
- Harassment or discriminatory comments
- Personal attacks
- Publishing private information
- Other unprofessional conduct

## Security

- Never include real credentials in contributions
- Report security vulnerabilities privately
- Follow secure coding practices
- Use parameterized credentials in examples

## Questions?

Feel free to open an issue for questions about contributing!