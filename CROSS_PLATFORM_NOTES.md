# Cross-Platform Development Notes

## Line Ending Issues

This project is developed on Windows but deployed on Linux. To prevent line ending issues:

### For Contributors

1. **Windows Users**:
   ```bash
   git config core.autocrlf true
   ```

2. **Linux/Mac Users**:
   ```bash
   git config core.autocrlf input
   ```

### If You Encounter "cannot execute: required file not found"

This error typically occurs when shell scripts have Windows line endings (CRLF) instead of Unix line endings (LF).

**Solution**:
```bash
# Install dos2unix
sudo apt-get install -y dos2unix

# Convert all shell scripts
find . -name "*.sh" -exec dos2unix {} \;
```

### File Types and Line Endings

- Shell scripts (`.sh`): Always LF
- Python files (`.py`): Always LF
- PowerShell scripts (`.ps1`): Always CRLF
- Docker files: Always LF
- YAML/JSON: Always LF

The `.gitattributes` file in this repository enforces these rules automatically.