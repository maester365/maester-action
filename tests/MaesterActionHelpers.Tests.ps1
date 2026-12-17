BeforeAll {
    . (Join-Path -Path $PSScriptRoot -ChildPath '..' -AdditionalChildPath 'script', 'MaesterActionHelpers.ps1')

    $script:Gallery = @(
        '3.0.1-preview', '3.0.0', '3.0.0-preview',
        '2.2.100-preview', '2.2.99-preview', '2.2.10-preview', '2.2.0', '2.1.0', '2.0.0',
        '1.3.137-preview', '1.3.0'
    )
}

Describe 'Get-MaesterMajorVersion' {
    It 'defaults to 3 when empty' {
        Get-MaesterMajorVersion -MajorVersion '' | Should -Be 3
    }
    It 'accepts <_>' -ForEach '2', '3', ' 3 ' {
        Get-MaesterMajorVersion -MajorVersion $_ | Should -Be ([int]$_.Trim())
    }
    It 'rejects <_>' -ForEach '1', '4', 'latest', '3.0' {
        { Get-MaesterMajorVersion -MajorVersion $_ } | Should -Throw '*not supported*'
    }
}

Describe 'Resolve-MaesterVersion' {
    Context 'major version 2' {
        It 'latest resolves to the newest 2.x stable release, not 3.0' {
            (Resolve-MaesterVersion -MaesterVersion 'latest' -MajorVersion 2 -AvailableVersions $Gallery).Version | Should -Be '2.2.0'
        }
        It 'empty is treated as latest' {
            (Resolve-MaesterVersion -MaesterVersion '' -MajorVersion 2 -AvailableVersions $Gallery).Version | Should -Be '2.2.0'
        }
        It 'preview resolves to the newest 2.x prerelease, comparing versions numerically' {
            $result = Resolve-MaesterVersion -MaesterVersion 'preview' -MajorVersion 2 -AvailableVersions $Gallery
            $result.Version | Should -Be '2.2.100-preview'
            $result.IsPrerelease | Should -BeTrue
        }
        It 'an exact 2.x version wins' {
            (Resolve-MaesterVersion -MaesterVersion '2.1.0' -MajorVersion 2).Version | Should -Be '2.1.0'
        }
        It 'an exact 1.x version still works, for pipelines pinned to an older release' {
            (Resolve-MaesterVersion -MaesterVersion '1.3.0' -MajorVersion 2).Version | Should -Be '1.3.0'
            (Resolve-MaesterVersion -MaesterVersion '1.3.137-preview' -MajorVersion 2).Version | Should -Be '1.3.137-preview'
        }
        It 'an exact 3.x version fails and explains how to opt in' {
            { Resolve-MaesterVersion -MaesterVersion '3.0.0' -MajorVersion 2 } | Should -Throw "*maester_major_version: '3'*"
        }
    }

    Context 'major version 3 (default)' {
        It 'latest resolves to the newest 3.x stable release' {
            (Resolve-MaesterVersion -MaesterVersion 'latest' -MajorVersion 3 -AvailableVersions $Gallery).Version | Should -Be '3.0.0'
        }
        It 'preview resolves to the newest 3.x release including prereleases' {
            (Resolve-MaesterVersion -MaesterVersion 'preview' -MajorVersion 3 -AvailableVersions $Gallery).Version | Should -Be '3.0.1-preview'
        }
        It 'a stable release wins over a prerelease of the same version' {
            (Resolve-MaesterVersion -MaesterVersion 'preview' -MajorVersion 3 -AvailableVersions '3.0.0-preview', '3.0.0').Version | Should -Be '3.0.0'
        }
        It 'preview finds a 3.0 prerelease before 3.0 is released' {
            (Resolve-MaesterVersion -MaesterVersion 'preview' -MajorVersion 3 -AvailableVersions '3.0.0-preview', '2.2.0').Version | Should -Be '3.0.0-preview'
        }
        It 'latest fails when no 3.x stable release exists yet' {
            { Resolve-MaesterVersion -MaesterVersion 'latest' -MajorVersion 3 -AvailableVersions '3.0.0-preview', '2.2.0' } | Should -Throw '*No Maester 3.x stable release*'
        }
        It 'an exact 1.x version fails' {
            { Resolve-MaesterVersion -MaesterVersion '1.3.0' -MajorVersion 3 } | Should -Throw "*maester_major_version is '3'*"
        }
        It 'an exact 2.x version fails' {
            { Resolve-MaesterVersion -MaesterVersion '2.2.0' -MajorVersion 3 } | Should -Throw "*maester_major_version is '3'*"
        }
    }

    It 'rejects a version that is not a number' {
        { Resolve-MaesterVersion -MaesterVersion 'newest' -MajorVersion 2 } | Should -Throw '*is not valid*'
    }
}

Describe 'Get-RemovedMaesterTag' {
    It 'finds All and Full regardless of case and spaces' {
        Get-RemovedMaesterTag -Tags 'CIS, all,Full,,EIDSCA' | Should -Be @('all', 'Full')
    }
    It 'returns nothing for other tags' {
        Get-RemovedMaesterTag -Tags 'CIS,Allowed,FullAccess' | Should -BeNullOrEmpty
    }
}

Describe 'Split-MaesterInputList' {
    It 'trims and drops empty entries' {
        Split-MaesterInputList -Value ' MT.1001, MT.1024.* ,,' | Should -Be @('MT.1001', 'MT.1024.*')
    }
    It 'returns nothing for an empty value' {
        Split-MaesterInputList -Value '' | Should -BeNullOrEmpty
    }
    It 'trims mail recipients written with spaces after the commas (issue 62)' {
        Split-MaesterInputList -Value 'a@contoso.com, b@contoso.com' | Should -Be @('a@contoso.com', 'b@contoso.com')
    }
    It 'is what Run-MaesterAction.ps1 uses for every comma-separated input (issue 62)' {
        $script = Get-Content -Raw -Path "$PSScriptRoot/../script/Run-MaesterAction.ps1"
        $script | Should -Not -Match "-split\s*','" -Because 'a bare -split keeps the spaces around each entry'
    }
}

Describe 'Test-MaesterUsesTestPath' {
    It 'Maester 2 always uses the workspace path' {
        Test-MaesterUsesTestPath -MajorVersion 2 -IncludePrivateTests $false | Should -BeTrue
        Test-MaesterUsesTestPath -MajorVersion 2 -IncludePrivateTests $true | Should -BeTrue
    }
    It 'Maester 3 uses the workspace path when the repository is checked out' {
        Test-MaesterUsesTestPath -MajorVersion 3 -IncludePrivateTests $true | Should -BeTrue
    }
    It 'Maester 3 runs without a path when there is no checkout' {
        Test-MaesterUsesTestPath -MajorVersion 3 -IncludePrivateTests $false | Should -BeFalse
    }
}

Describe 'Copy-MaesterPreviousResult' {
    BeforeEach {
        $script:source = Join-Path -Path $TestDrive -ChildPath ([guid]::NewGuid())
        $script:output = Join-Path -Path $TestDrive -ChildPath ([guid]::NewGuid())
    }
    It 'returns nothing when no folder was downloaded' {
        Copy-MaesterPreviousResult -SourcePath '' -OutputFolder $output | Should -BeNullOrEmpty
        Copy-MaesterPreviousResult -SourcePath $source -OutputFolder $output | Should -BeNullOrEmpty
        Test-Path -LiteralPath $output | Should -BeFalse
    }
    It 'copies each job''s test-results.json as TestResults-previous-<n>.json' {
        foreach ($job in 'maester-test-results-latest-a', 'maester-test-results-latest-b') {
            New-Item -Path (Join-Path $source $job) -ItemType Directory -Force | Out-Null
            Set-Content -Path (Join-Path $source $job 'test-results.json') -Value "{`"Job`":`"$job`"}"
            Set-Content -Path (Join-Path $source $job 'test-results-affected-objects.json') -Value '{}'
        }
        $copied = @(Copy-MaesterPreviousResult -SourcePath $source -OutputFolder $output)
        $copied | Split-Path -Leaf | Should -Be @('TestResults-previous-1.json', 'TestResults-previous-2.json')
        (Get-Content -Raw -LiteralPath $copied[0]) | Should -Match 'latest-a'
        @(Get-ChildItem -LiteralPath $output -File).Count | Should -Be 2
    }
    It 'returns nothing when the artifact has no test-results.json' {
        New-Item -Path $source -ItemType Directory -Force | Out-Null
        Set-Content -Path (Join-Path $source 'test-results.html') -Value '<html/>'
        Copy-MaesterPreviousResult -SourcePath $source -OutputFolder $output | Should -BeNullOrEmpty
    }
}

Describe 'Get-MaesterInitialDomain' {
    It 'returns the initial domain, not the default custom domain' {
        $organization = @{
            value = @(
                @{
                    verifiedDomains = @(
                        @{ name = 'contoso.com'; isDefault = $true; isInitial = $false }
                        @{ name = 'contoso.onmicrosoft.com'; isDefault = $false; isInitial = $true }
                    )
                }
            )
        }
        Get-MaesterInitialDomain -Organization $organization | Should -Be 'contoso.onmicrosoft.com'
    }
    It 'reads a response converted from JSON' {
        $organization = '{"value":[{"verifiedDomains":[{"name":"fabrikam.onmicrosoft.com","isInitial":true}]}]}' | ConvertFrom-Json
        Get-MaesterInitialDomain -Organization $organization | Should -Be 'fabrikam.onmicrosoft.com'
    }
    It 'returns nothing when no domain is initial' {
        $organization = @{ value = @(@{ verifiedDomains = @(@{ name = 'contoso.com'; isInitial = $false }) }) }
        Get-MaesterInitialDomain -Organization $organization | Should -BeNullOrEmpty
    }
    It 'returns nothing for an empty response' {
        Get-MaesterInitialDomain -Organization $null | Should -BeNullOrEmpty
        Get-MaesterInitialDomain -Organization @{ value = @() } | Should -BeNullOrEmpty
    }
}
