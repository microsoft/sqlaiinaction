BeforeAll {
    $agentScript = Join-Path $PSScriptRoot 'Test-AgentPath.ps1'

    function copilot {
        $arguments = $args
        if ($Arguments[0] -eq 'mcp') {
            'zavalivesite-sql alternate-server'
        } else {
            @{ arguments = @($Arguments) } | ConvertTo-Json -Compress
        }
        $global:LASTEXITCODE = 0
    }
}

Describe 'Test-AgentPath enforced tool boundary' {
    BeforeEach {
        Mock Invoke-WebRequest { [pscustomobject]@{ StatusCode = 406 } }
    }

    It 'exposes only the six workflow tools and denies local execution for <Server>' -ForEach @(
        @{ Server = 'zavalivesite-sql' }
        @{ Server = 'alternate-server' }
    ) {
        $transcript = Join-Path $TestDrive 'transcript.jsonl'
        & $agentScript -McpServer $Server -TranscriptPath $transcript

        $arguments = (Get-Content -LiteralPath $transcript -Raw | ConvertFrom-Json).arguments
        $arguments | Should -Not -Contain '--allow-all-tools'
        $start = [array]::IndexOf($arguments, '--available-tools') + 1
        $tools = @('read_records', 'hybrid_search', 'dx_index_exists',
            'dx_resource_pressure', 'dx_deadlock_recent', 'generate_mitigation')
        ($arguments[$start..($start + 5)] -join ',') |
            Should -Be (($tools | ForEach-Object { "$Server-$_" }) -join ',')
        $arguments[$start + 6] | Should -Be '--allow-tool'
        foreach ($tool in $tools) {
            $arguments | Should -Contain "$Server($tool)"
        }
        $arguments | Should -Not -Contain $Server
        $arguments | Should -Contain '--disable-builtin-mcps'
        $denied = for ($i = 0; $i -lt $arguments.Count; $i++) {
            if ($arguments[$i] -eq '--deny-tool') { $arguments[$i + 1] }
        }
        $denied | Should -Contain 'shell'
        $denied | Should -Contain 'write'
    }

    It 'rejects tool-selector injection in the server name before making network requests' {
        { & $agentScript -McpServer 'server(shell)' } | Should -Throw '*does not match*pattern*'
        Should -Invoke Invoke-WebRequest -Times 0
    }
}
