<#
.SYNOPSIS
    Helper functions for Run-MaesterAction.ps1.

.DESCRIPTION
    These functions contain no side effects (no module installs, no network calls) so they can be unit tested.
    They decide which Maester version to install for the 'maester_version' and 'maester_major_version' inputs,
    and validate inputs that changed in Maester 3.0.
#>

# The Maester major versions this action knows how to run.
$script:SupportedMaesterMajorVersions = @(2, 3)

function ConvertTo-MaesterSemVer {
    <#
    .SYNOPSIS
        Parses a PowerShell Gallery version string such as '2.2.0' or '2.2.100-preview'.
        Returns $null when the string is not a valid version.
    #>
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param (
        [Parameter(Mandatory = $true)]
        [AllowEmptyString()]
        [string]$Version
    )

    $text = $Version.Trim()
    $basePart, $prerelease = $text -split '-', 2
    $base = $null
    if (-not [version]::TryParse($basePart, [ref]$base)) {
        return $null
    }

    [pscustomobject]@{
        Text       = $text
        Major      = $base.Major
        Base       = $base
        Prerelease = if ($prerelease) { $prerelease } else { '' }
    }
}

function Get-MaesterMajorVersion {
    <#
    .SYNOPSIS
        Validates the 'maester_major_version' input and returns it as an integer.
        Throws a message suitable for the workflow log when the value is not supported.
    #>
    [CmdletBinding()]
    [OutputType([int])]
    param (
        [Parameter(Mandatory = $true)]
        [AllowEmptyString()]
        [string]$MajorVersion
    )

    $value = $MajorVersion.Trim()
    if ([string]::IsNullOrEmpty($value)) {
        $value = '3'
    }

    $major = 0
    if (-not [int]::TryParse($value, [ref]$major) -or $major -notin $script:SupportedMaesterMajorVersions) {
        throw "maester_major_version '$MajorVersion' is not supported. Use one of: $($script:SupportedMaesterMajorVersions -join ', ')."
    }
    return $major
}

function Select-MaesterVersion {
    <#
    .SYNOPSIS
        Picks the newest version within a major version from a list of available version strings.
    .PARAMETER AllowPrerelease
        Include prerelease (preview) versions. A stable release wins over a prerelease of the same version,
        which matches how Install-Module -AllowPrerelease picks the newest version.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param (
        [Parameter(Mandatory = $true)]
        [AllowEmptyCollection()]
        [string[]]$AvailableVersions,

        [Parameter(Mandatory = $true)]
        [int]$MajorVersion,

        [switch]$AllowPrerelease
    )

    $candidates = foreach ($version in $AvailableVersions) {
        $parsed = ConvertTo-MaesterSemVer -Version $version
        if ($null -eq $parsed -or $parsed.Major -ne $MajorVersion) { continue }
        if (-not $AllowPrerelease -and $parsed.Prerelease) { continue }
        $parsed
    }

    $newest = $candidates | Sort-Object -Property `
        @{ Expression = { $_.Base }; Descending = $true }, `
        @{ Expression = { [string]::IsNullOrEmpty($_.Prerelease) }; Descending = $true }, `
        @{ Expression = { $_.Prerelease }; Descending = $true } |
        Select-Object -First 1

    if ($null -eq $newest) {
        return $null
    }
    return $newest.Text
}

function Resolve-MaesterVersion {
    <#
    .SYNOPSIS
        Works out which Maester version to install from the 'maester_version' and 'maester_major_version' inputs.

    .DESCRIPTION
        - 'latest' (or empty): the newest stable release within the major version.
        - 'preview': the newest release within the major version, including prereleases.
        - an exact version: that version, which must belong to the major version. Major version 2 also
          accepts exact 1.x versions, so pipelines pinned to an older release keep working.

        Returns an object with Version (the exact version string to install), Major and IsPrerelease.

    .PARAMETER AvailableVersions
        The versions published to the gallery. Only needed for 'latest' and 'preview'.
    #>
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param (
        [Parameter(Mandatory = $true)]
        [AllowEmptyString()]
        [string]$MaesterVersion,

        [Parameter(Mandatory = $true)]
        [int]$MajorVersion,

        [AllowEmptyCollection()]
        [string[]]$AvailableVersions = @()
    )

    $requested = $MaesterVersion.Trim()
    if ([string]::IsNullOrEmpty($requested)) {
        $requested = 'latest'
    }

    if ($requested -in 'latest', 'preview') {
        $allowPrerelease = $requested -eq 'preview'
        $selected = Select-MaesterVersion -AvailableVersions $AvailableVersions -MajorVersion $MajorVersion -AllowPrerelease:$allowPrerelease
        if (-not $selected) {
            $kind = if ($allowPrerelease) { 'release or preview' } else { 'stable release' }
            throw "No Maester $MajorVersion.x $kind was found in the PowerShell Gallery for maester_version '$requested' and maester_major_version '$MajorVersion'."
        }
        $parsed = ConvertTo-MaesterSemVer -Version $selected
    } else {
        $parsed = ConvertTo-MaesterSemVer -Version $requested
        if ($null -eq $parsed) {
            throw "maester_version '$MaesterVersion' is not valid. Use 'latest', 'preview' or an exact version number such as '$MajorVersion.0.0'."
        }
        # Major version 2 is the pre-3.0 default, so it also accepts exact pins to older releases (1.x).
        $belongsToMajor = $parsed.Major -eq $MajorVersion -or ($MajorVersion -eq 2 -and $parsed.Major -lt 2)
        if (-not $belongsToMajor) {
            if ($parsed.Major -ge 3 -and $MajorVersion -lt 3) {
                throw "maester_version '$requested' is a Maester $($parsed.Major) release, but maester_major_version is '$MajorVersion'. To opt in to Maester $($parsed.Major), also set maester_major_version: '$($parsed.Major)'. See https://maester.dev/docs/upgrading-from-2x before you upgrade."
            }
            throw "maester_version '$requested' is a Maester $($parsed.Major) release, but maester_major_version is '$MajorVersion'. Set maester_major_version: '$($parsed.Major)' or pick a $MajorVersion.x version."
        }
    }

    [pscustomobject]@{
        Version      = $parsed.Text
        Major        = $parsed.Major
        IsPrerelease = -not [string]::IsNullOrEmpty($parsed.Prerelease)
    }
}

function Get-RemovedMaesterTag {
    <#
    .SYNOPSIS
        Returns the tags that were removed in Maester 3.0 ('All' and 'Full') found in a comma separated tag list.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param (
        [Parameter(Mandatory = $true)]
        [AllowEmptyString()]
        [string]$Tags
    )

    $Tags -split ',' | ForEach-Object { $_.Trim() } | Where-Object { $_ -in 'All', 'Full' } | Select-Object -Unique
}

function Split-MaesterInputList {
    <#
    .SYNOPSIS
        Splits a comma separated action input into a trimmed list without empty entries.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param (
        [Parameter(Mandatory = $true)]
        [AllowEmptyString()]
        [string]$Value
    )

    $Value -split ',' | ForEach-Object { $_.Trim() } | Where-Object { $_ }
}

function Test-MaesterUsesTestPath {
    <#
    .SYNOPSIS
        Returns whether Invoke-Maester should get -Path (the workspace with the checked out tests).
    .DESCRIPTION
        Maester 2 always runs the tests from the workspace (public-tests and the checked out repository).
        Maester 3 ships the built-in tests in the module, so without a checkout (include_private_tests: false)
        there is nothing in the workspace to run and Invoke-Maester runs without -Path.
    #>
    [CmdletBinding()]
    [OutputType([bool])]
    param (
        [Parameter(Mandatory = $true)]
        [int]$MajorVersion,

        [Parameter(Mandatory = $true)]
        [bool]$IncludePrivateTests
    )

    $MajorVersion -lt 3 -or $IncludePrivateTests
}

function Copy-MaesterPreviousResult {
    <#
    .SYNOPSIS
        Copies the results of the workflow's last run into the output folder, where Maester 3 looks for them.
    .DESCRIPTION
        Maester 3 compares a run with the newest TestResults-*.json file in its output folder for the same tenant
        and shows the differences as "Changes since last run" in the report. The action names its results
        test-results.json and starts every run in a clean workspace, so it downloads the last run's artifact and
        copies each test-results.json in it (one per job of a matrix) to TestResults-previous-<n>.json.
        Maester skips a file for another tenant, so a matrix over several tenants compares each with its own.

        Returns the paths of the copied files, so they can be removed before the artifact is uploaded.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param (
        # The folder the previous artifacts were downloaded to. Empty or missing: nothing is copied.
        [Parameter(Mandatory = $true)]
        [AllowEmptyString()]
        [string]$SourcePath,

        # The output folder of this run.
        [Parameter(Mandatory = $true)]
        [string]$OutputFolder
    )

    if ([string]::IsNullOrWhiteSpace($SourcePath) -or -not (Test-Path -LiteralPath $SourcePath -PathType Container)) {
        return
    }

    $files = @(Get-ChildItem -LiteralPath $SourcePath -Filter 'test-results.json' -File -Recurse -ErrorAction SilentlyContinue |
            Sort-Object -Property FullName)
    if ($files.Count -eq 0) { return }

    New-Item -Path $OutputFolder -ItemType Directory -Force | Out-Null
    $index = 1
    foreach ($file in $files) {
        $destination = Join-Path -Path $OutputFolder -ChildPath "TestResults-previous-$index.json"
        Copy-Item -LiteralPath $file.FullName -Destination $destination -Force
        $destination
        $index++
    }
}

function Get-MaesterInitialDomain {
    <#
    .SYNOPSIS
        Returns the tenant's initial .onmicrosoft.com domain from a Microsoft Graph organization response.
    .DESCRIPTION
        Connect-IPPSSession needs the primary .onmicrosoft.com domain as -Organization for app-only
        authentication. The default domain can be a custom domain, so use the initial one instead.
        Pass the response of GET /v1.0/organization?$select=verifiedDomains (Directory.Read.All, which
        Maester already needs). Returns nothing when no initial domain is listed.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param (
        [Parameter(Mandatory = $true)]
        [AllowNull()]
        $Organization
    )

    if ($null -eq $Organization) { return }
    $organizations = if ($Organization -is [System.Collections.IDictionary] -and $Organization.Contains('value')) {
        $Organization['value']
    } elseif ($Organization.PSObject.Properties['value']) {
        $Organization.value
    } else {
        $Organization
    }

    foreach ($org in @($organizations)) {
        foreach ($domain in @($org.verifiedDomains)) {
            if ($domain -and $domain.isInitial -eq $true -and -not [string]::IsNullOrWhiteSpace($domain.name)) {
                return [string]$domain.name
            }
        }
    }
}
