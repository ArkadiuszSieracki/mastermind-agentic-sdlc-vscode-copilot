Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

Describe 'RAG query graph modes' {
    BeforeAll {
        $queryScriptPath = 'c:\Repos\MartousHome\.github\agents\query-rag-graph.ps1'
        $artifactPathsSource = 'c:\Repos\MartousHome\.mastermind\config\artifact-paths.json'
    }

    BeforeEach {
        $configDir = Join-Path $TestDrive '.mastermind\config'
        New-Item -ItemType Directory -Path $configDir -Force | Out-Null
        Copy-Item -Path $artifactPathsSource -Destination (Join-Path $configDir 'artifact-paths.json') -Force
    }

    It 'returns decision timeline revisions' {
        Push-Location $TestDrive
        try {
            New-Item -ItemType Directory -Path '.\.github\agents\rag' -Force | Out-Null

            $nodes = @(
                '{"id":"decision:sample-decision","type":"decision","title":"Sample decision","text":"Base decision","domain":"general","path":".mastermind/decisions/sample-decision.json","tags":["decision"],"metadata":{"hash":"x"}}',
                '{"id":"decision_revision:sample-decision:v1","type":"decision_revision","title":"Sample decision (v1)","text":"rev1","domain":"general","path":".mastermind/decisions/sample-decision.json","tags":["decision","revision"],"metadata":{"changed_at":"2026-04-18T10:00:00Z","revision":"v1"}}',
                '{"id":"decision_revision:sample-decision:v2","type":"decision_revision","title":"Sample decision (v2)","text":"rev2","domain":"general","path":".mastermind/decisions/sample-decision.json","tags":["decision","revision"],"metadata":{"changed_at":"2026-04-19T10:00:00Z","revision":"v2"}}'
            )
            Set-Content -Path '.\.github\agents\rag\nodes.jsonl' -Value $nodes

            $edges = @(
                '{"from":"decision:sample-decision","relation":"has_revision","to":"decision_revision:sample-decision:v1","metadata":{}}',
                '{"from":"decision:sample-decision","relation":"has_revision","to":"decision_revision:sample-decision:v2","metadata":{}}',
                '{"from":"decision_revision:sample-decision:v2","relation":"supersedes_revision","to":"decision_revision:sample-decision:v1","metadata":{}}'
            )
            Set-Content -Path '.\.github\agents\rag\edges.jsonl' -Value $edges
            Set-Content -Path '.\.github\agents\rag\token-index.json' -Value '{}'

            $json = & $queryScriptPath -ProjectRoot $TestDrive -RagDir '.github/agents/rag' -QueryMode decision-timeline -DecisionId sample-decision -Limit 5 -EmitJson | Out-String
            $result = $json | ConvertFrom-Json

            $result.query_mode | Should -Be 'decision-timeline'
            $result.result_count | Should -Be 2
            @($result.results)[0].node.id | Should -Be 'decision_revision:sample-decision:v1'
            @($result.results)[1].node.id | Should -Be 'decision_revision:sample-decision:v2'
        }
        finally {
            Pop-Location
        }
    }

    It 'returns decision taxonomy neighbors' {
        Push-Location $TestDrive
        try {
            New-Item -ItemType Directory -Path '.\.github\agents\rag' -Force | Out-Null

            $nodes = @(
                '{"id":"decision:sample-decision","type":"decision","title":"Sample decision","text":"Base decision","domain":"general","path":".mastermind/decisions/sample-decision.json","tags":["decision"],"metadata":{"hash":"x"}}',
                '{"id":"category:general","type":"category","title":"General","text":"Category","domain":"general","path":"","tags":["decision-taxonomy"],"metadata":{}}',
                '{"id":"tech_feature:sample-feature","type":"tech_feature","title":"Sample feature","text":"Feature","domain":"general","path":"","tags":["decision-taxonomy"],"metadata":{}}',
                '{"id":"user_story:sample-story","type":"user_story","title":"Sample story","text":"Story","domain":"general","path":"","tags":["decision-taxonomy"],"metadata":{}}'
            )
            Set-Content -Path '.\.github\agents\rag\nodes.jsonl' -Value $nodes

            $edges = @(
                '{"from":"decision:sample-decision","relation":"belongs_to_category","to":"category:general","metadata":{}}',
                '{"from":"decision:sample-decision","relation":"supports_tech_feature","to":"tech_feature:sample-feature","metadata":{}}',
                '{"from":"decision:sample-decision","relation":"traces_to_story","to":"user_story:sample-story","metadata":{}}'
            )
            Set-Content -Path '.\.github\agents\rag\edges.jsonl' -Value $edges
            Set-Content -Path '.\.github\agents\rag\token-index.json' -Value '{}'

            $json = & $queryScriptPath -ProjectRoot $TestDrive -RagDir '.github/agents/rag' -QueryMode decision-taxonomy -DecisionId sample-decision -Limit 10 -EmitJson | Out-String
            $result = $json | ConvertFrom-Json
            $types = @($result.results | ForEach-Object { [string]$_.node.type })
            $typesJoined = ($types -join ',')

            $result.query_mode | Should -Be 'decision-taxonomy'
            $result.result_count | Should -Be 3
            $typesJoined | Should -Match 'category'
            $typesJoined | Should -Match 'tech_feature'
            $typesJoined | Should -Match 'user_story'
        }
        finally {
            Pop-Location
        }
    }
}
