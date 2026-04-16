param(
    [string]$EnvFile = ".env"
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

function Import-SimpleEnvFile {
    param([Parameter(Mandatory = $true)][string]$Path)

    if (-not (Test-Path -LiteralPath $Path)) {
        throw "Env file not found: $Path"
    }

    $map = @{}
    foreach ($line in Get-Content -LiteralPath $Path -Encoding UTF8) {
        $trimmed = $line.Trim()

        if ([string]::IsNullOrWhiteSpace($trimmed)) { continue }
        if ($trimmed.StartsWith("#")) { continue }
        if ($trimmed -notmatch "^[^=]+=(.*)$") { continue }

        $key, $value = $trimmed -split "=", 2
        $key = $key.Trim()
        $value = $value.Trim()

        if (($value.StartsWith('"') -and $value.EndsWith('"')) -or ($value.StartsWith("'") -and $value.EndsWith("'"))) {
            if ($value.Length -ge 2) {
                $value = $value.Substring(1, $value.Length - 2)
            }
        }

        $map[$key] = $value
    }

    return $map
}

function New-BasicAuthHeader {
    param(
        [string]$Username,
        [string]$PasswordOrToken
    )

    $pair = "${Username}:$PasswordOrToken"
    $bytes = [System.Text.Encoding]::ASCII.GetBytes($pair)
    $basicAuth = [Convert]::ToBase64String($bytes)

    return @{
        Authorization = "Basic $basicAuth"
        Accept        = "application/json"
    }
}

function Invoke-ConfluenceGet {
    param(
        [Parameter(Mandatory = $true)][string]$Url,
        [Parameter(Mandatory = $true)][hashtable]$Headers
    )

    try {
        return Invoke-RestMethod -Uri $Url -Headers $Headers -Method Get
    }
    catch {
        throw ("Request failed: {0}`n{1}" -f $Url, $_.Exception.Message)
    }
}

function Get-AllPages {
    param(
        [string]$BaseUrl,
        [string]$SpaceKey,
        [hashtable]$Headers
    )

    $start = 0
    $limit = 100
    $pages = @()

    while ($true) {
        $url = "$BaseUrl/rest/api/content?spaceKey=$([uri]::EscapeDataString($SpaceKey))&type=page&limit=$limit&start=$start"
        $resp = Invoke-ConfluenceGet -Url $url -Headers $Headers

        if ($resp.results) {
            $pages += $resp.results
        }

        $returned = @($resp.results).Count
        if ($returned -lt $limit) {
            break
        }

        $start += $limit
    }

    return $pages
}

function Get-AttachmentsForPage {
    param(
        [string]$BaseUrl,
        [string]$PageId,
        [hashtable]$Headers
    )

    $start = 0
    $limit = 100
    $attachments = @()

    while ($true) {
        $url = "$BaseUrl/rest/api/content/$PageId/child/attachment?limit=$limit&start=$start&expand=version,metadata"
        $resp = Invoke-ConfluenceGet -Url $url -Headers $Headers

        if ($resp.results) {
            $attachments += $resp.results
        }

        $returned = @($resp.results).Count
        if ($returned -lt $limit) {
            break
        }

        $start += $limit
    }

    return $attachments
}

function Is-GliffyAttachment {
    param($Attachment)

    $fileName = [string]$Attachment.title
    $mediaType = ""

    if ($null -ne $Attachment.metadata -and $null -ne $Attachment.metadata.mediaType) {
        $mediaType = [string]$Attachment.metadata.mediaType
    }

    if ($mediaType -eq "application/gliffy+json") { return $true }
    if ($fileName -match "\.gliffy$") { return $true }
    if ($fileName -match "gliffy") { return $true }

    return $false
}

function Get-SafeFilePart {
    param([string]$Value)

    $safe = $Value
    foreach ($char in [System.IO.Path]::GetInvalidFileNameChars()) {
        $safe = $safe.Replace($char, "_")
    }
    return $safe.Trim()
}

function Get-TargetFileName {
    param($Attachment)

    $name = [string]$Attachment.title
    $mediaType = ""

    if ($null -ne $Attachment.metadata -and $null -ne $Attachment.metadata.mediaType) {
        $mediaType = [string]$Attachment.metadata.mediaType
    }

    $safeName = Get-SafeFilePart -Value $name

    if ([string]::IsNullOrWhiteSpace($safeName)) {
        $safeName = "attachment-$($Attachment.id)"
    }

    if ($mediaType -eq "application/gliffy+json" -and -not ($safeName -match "\.json$")) {
        return "$safeName.json"
    }

    return $safeName
}

$envMap = Import-SimpleEnvFile -Path $EnvFile

$requiredKeys = @("BASE_URL", "SPACE_KEY", "USERNAME", "PASSWORD", "OUT_DIR")
foreach ($key in $requiredKeys) {
    if (-not $envMap.ContainsKey($key) -or [string]::IsNullOrWhiteSpace($envMap[$key])) {
        throw "Missing required env value: $key"
    }
}

$BaseUrl = $envMap["BASE_URL"].TrimEnd("/")
$SpaceKey = $envMap["SPACE_KEY"]
$Username = $envMap["USERNAME"]
$PasswordOrToken = $envMap["PASSWORD"]
$OutDir = $envMap["OUT_DIR"]

$Headers = New-BasicAuthHeader -Username $Username -PasswordOrToken $PasswordOrToken

New-Item -ItemType Directory -Force -Path $OutDir | Out-Null
$LogPath = Join-Path $OutDir "gliffy-export-log.csv"
$LogRows = New-Object System.Collections.Generic.List[object]

Write-Host "Reading pages from space '$SpaceKey' at $BaseUrl ..."
$pages = Get-AllPages -BaseUrl $BaseUrl -SpaceKey $SpaceKey -Headers $Headers
Write-Host "Pages found: $($pages.Count)"

foreach ($page in $pages) {
    $pageId = [string]$page.id
    $pageTitle = [string]$page.title
    $safePageTitle = Get-SafeFilePart -Value $pageTitle
    $pageDir = Join-Path $OutDir "$safePageTitle-$pageId"

    Write-Host "Checking page: $pageTitle ($pageId)"
    $attachments = Get-AttachmentsForPage -BaseUrl $BaseUrl -PageId $pageId -Headers $Headers

    foreach ($att in $attachments) {
        if (-not (Is-GliffyAttachment -Attachment $att)) {
            continue
        }

        $downloadRel = $null
        if ($null -ne $att._links) {
            $downloadRel = $att._links.download
        }

        $attachmentName = [string]$att.title

        if ([string]::IsNullOrWhiteSpace($downloadRel)) {
            Write-Warning "Skipping attachment without download link: $attachmentName"
            continue
        }

        $mediaType = $null
        if ($null -ne $att.metadata) {
            $mediaType = $att.metadata.mediaType
        }

        $downloadUrl = "$BaseUrl$downloadRel"
        $targetName = Get-TargetFileName -Attachment $att
        $targetFile = Join-Path $pageDir $targetName

        $LogRows.Add([pscustomobject]@{
            PageId         = $pageId
            PageTitle      = $pageTitle
            AttachmentId   = [string]$att.id
            AttachmentName = $attachmentName
            MediaType      = [string]$mediaType
            DownloadUrl    = $downloadUrl
            SavedAs        = $targetFile
        }) | Out-Null

        New-Item -ItemType Directory -Force -Path $pageDir | Out-Null
        Write-Host "  Downloading: $attachmentName"
        Invoke-WebRequest -Uri $downloadUrl -Headers $Headers -OutFile $targetFile
    }
}

$LogRows | Export-Csv -Path $LogPath -NoTypeInformation -Encoding UTF8
Write-Host "Done. Log written to: $LogPath"