BeforeAll {
    $joinScript = Join-Path $PSScriptRoot 'Join-NimClient.ps1'

    function New-TestCertificate {
        param(
            [string]$Name = 'nim-aks.local',
            [datetimeoffset]$NotBefore = [datetimeoffset]::Now.AddDays(-1),
            [datetimeoffset]$NotAfter = [datetimeoffset]::Now.AddDays(1),
            [string]$Path
        )
        $key = [System.Security.Cryptography.RSA]::Create(2048)
        try {
            $request = [System.Security.Cryptography.X509Certificates.CertificateRequest]::new(
                "CN=$Name", $key, [System.Security.Cryptography.HashAlgorithmName]::SHA256,
                [System.Security.Cryptography.RSASignaturePadding]::Pkcs1)
            $san = [System.Security.Cryptography.X509Certificates.SubjectAlternativeNameBuilder]::new()
            $san.AddDnsName($Name)
            $request.CertificateExtensions.Add($san.Build())
            $cert = $request.CreateSelfSigned($NotBefore, $NotAfter)
            try {
                [IO.File]::WriteAllBytes($Path, $cert.Export(
                    [System.Security.Cryptography.X509Certificates.X509ContentType]::Cert))
            } finally {
                $cert.Dispose()
            }
        } finally {
            $key.Dispose()
        }
    }
}

Describe 'Join-NimClient authenticated certificate bootstrap' {
    BeforeEach {
        $certificatePath = Join-Path $TestDrive 'trusted.cer'
        New-TestCertificate -Path $certificatePath
        Mock Start-Process { [pscustomobject]@{ ExitCode = 0 } }
    }

    It 'imports the validated bytes even if the source file changes before elevation' {
        $expected = [Convert]::ToBase64String([IO.File]::ReadAllBytes($certificatePath))
        Mock Start-Process {
            if ($ArgumentList -notcontains '-EncodedCommand') {
                [IO.File]::WriteAllText($certificatePath, 'replaced after validation')
            }
            [pscustomobject]@{ ExitCode = 0 }
        }

        & $joinScript -CertificatePath $certificatePath -IngressIP '192.0.2.1'

        Should -Invoke Start-Process -Times 1 -Exactly -ParameterFilter {
            if ($ArgumentList -notcontains '-EncodedCommand') { return $false }
            $command = [Text.Encoding]::Unicode.GetString(
                [Convert]::FromBase64String($ArgumentList[-1]))
            $creation = ($command -split '\r?\n')[1]
            $imported = & ([scriptblock]::Create($creation + '; $cert'))
            try {
                [Convert]::ToBase64String($imported.RawData) -eq $expected -and
                    $command -notmatch 'Import-Certificate|s_client'
            } finally {
                $imported.Dispose()
            }
        }
        Should -Invoke Start-Process -Times 2 -Exactly
    }

    It 'rejects a certificate for another hostname before privileged changes' {
        New-TestCertificate -Name 'other.example' -Path $certificatePath
        { & $joinScript -CertificatePath $certificatePath -IngressIP '192.0.2.1' } |
            Should -Throw '*does not match hostname*'
        Should -Invoke Start-Process -Times 0
    }

    It 'rejects an expired certificate before privileged changes' {
        New-TestCertificate -NotBefore ([datetimeoffset]::Now.AddDays(-3)) `
            -NotAfter ([datetimeoffset]::Now.AddDays(-1)) -Path $certificatePath
        { & $joinScript -CertificatePath $certificatePath -IngressIP '192.0.2.1' } |
            Should -Throw '*expired or not yet valid*'
        Should -Invoke Start-Process -Times 0
    }

    It 'rejects a future certificate before privileged changes' {
        New-TestCertificate -NotBefore ([datetimeoffset]::Now.AddDays(1)) `
            -NotAfter ([datetimeoffset]::Now.AddDays(2)) -Path $certificatePath
        { & $joinScript -CertificatePath $certificatePath -IngressIP '192.0.2.1' } |
            Should -Throw '*expired or not yet valid*'
        Should -Invoke Start-Process -Times 0
    }

    It 'rejects malformed certificate input before privileged changes' {
        [IO.File]::WriteAllText($certificatePath, 'not a certificate')
        { & $joinScript -CertificatePath $certificatePath -IngressIP '192.0.2.1' } | Should -Throw
        Should -Invoke Start-Process -Times 0
    }

    It 'reports elevated import failures instead of claiming success' {
        Mock Start-Process { [pscustomobject]@{ ExitCode = 1 } } `
            -ParameterFilter { $ArgumentList -contains '-EncodedCommand' }
        { & $joinScript -CertificatePath $certificatePath -IngressIP '192.0.2.1' } |
            Should -Throw '*Certificate import failed*'
    }
}
