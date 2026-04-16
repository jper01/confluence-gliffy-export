# Confluence Gliffy Export

Small PowerShell utility to bulk-export Gliffy source attachments from a Confluence space.

The exported files are saved as `.json` files and can be imported into draw.io.

## Features

- reads configuration from a `.env` file
- loads all pages from a Confluence space
- checks all page attachments
- downloads only Gliffy source files
- saves exported files as `.json`
- writes a CSV log file


## Configuration of the `.env` file

- `BASE_URL`  
  Base URL of your Confluence instance, for example `https://confluence.example.com`

- `SPACE_KEY`  
  Key of the Confluence space you want to export, for example `DOCS`

- `USERNAME`  
  Username used for authentication

- `PASSWORD`  
  Password or API token for that user

- `OUT_DIR`  
  Local output directory where exported files and the CSV log will be written


## Command line usage

Use the default `.env` in the current directory:

```powershell
.\confluence-gliffy-export.ps1
```

Use a specific `.env` file:

```powershell
.\confluence-gliffy-export.ps1 -EnvFile "C:\Temp\confluence-gliffy-export\.env"
```
