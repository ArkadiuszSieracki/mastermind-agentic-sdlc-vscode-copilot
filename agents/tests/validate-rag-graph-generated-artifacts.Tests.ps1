Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

Describe 'validate-rag-graph generated artifacts stale filter' {
    BeforeAll {
        $validateRagScriptPath = Join-Path $PSScriptRoot '..\validate-rag-graph.ps1'
    }

    It 'ignores stale-check for generated rag artifacts but still flags regular files as stale' {
        Push-Location $TestDrive
        try {
            New-Item -ItemType Directory -Path '.\.github\agents\rag' -Force | Out-Null
            New-Item -ItemType Directory -Path '.\martous-front\src\wizard\components' -Force | Out-Null

            Set-Content -Path '.\martous-front\src\wizard\components\Panel.ts' -Value 'export const panel = true;'

            Set-Content -Path '.\.github\agents\rag\nodes.jsonl' -Value @(
                '{"id":"file:generated:nodes","type":"code_file","title":"Generated nodes","text":"","domain":"rag","path":".github\\agents\\rag\\NODES.jsonl","tags":["generated"],"metadata":{"hash":"deadbeef"}}',
                '{"id":"file:martous-front/src/wizard/components/Panel.ts","type":"code_file","title":"Panel","text":"","domain":"wizard","path":"martous-front/src/wizard/components/Panel.ts","tags":["code"],"metadata":{"hash":"ffff"}}'
            )

            $validation = & $validateRagScriptPath -ProjectRoot $TestDrive -RagDir '.github/agents/rag' -EmitJson | ConvertFrom-Json

            $validation.stale_count | Should -Be 1
            $validation.stale_nodes[0].id | Should -Be 'file:martous-front/src/wizard/components/Panel.ts'
            $validation.stale_nodes[0].reason | Should -Be 'hash-mismatch'
        }
        finally {
            Pop-Location
        }
    }
}
