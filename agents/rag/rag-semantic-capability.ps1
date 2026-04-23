Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

function Get-CapabilityRules {
    $rows = @'
identity-access|(identity|login|signin|jwt|token|refresh.?token|oauth|openid|authentication)
authz-policy|(authoriz|policy|role.?based|permission|claim|access.?control|rbac|abac)
wizard-session-flow|(wizard.?session|session.?wizard|wizard.?flow|step.?state|step.?transition|iwizardsession)
wizard-catalog|(wizard.?catalog|catalog.?wizard|wizardcatalog|icatalog|device.?catalog|room.?catalog)
training-run|(training.?run|run.?training|trainer|epoch|fine.?tun|fit\(|learning.?rate)
dataset-management|(dataset|training.?set|data.?split|ingestion|data.?source|metadata\.csv|annotation)
model-checkpoint|(checkpoint|model.?dir|artifact|save.?model|load.?model|snapshot|state_dict)
model-lineage|(lineage|parent.?model|base.?model|derived.?model|model.?version|provenance)
audio-capture|(microphone|audio.?capture|recording|wav|pcm|naudio|input.?device|sample.?rate)
speech-recognition|(speech.?recogn|transcrib|stt|asr|wave2vec|whisper|decoder|language.?model)
bdd-quality|(gherkin|scenario|given\s+|when\s+|then\s+|acceptance.?criteria|bdd|cucumber|reqnroll)
test-automation|(pytest|pester|cucumber|reqnroll|test.?runner|coverage|ci.?test|spec\b|feature.?file)
rag-graph|(rag|knowledge.?graph|node.?edge|retriev|embedding|chunk|semantic.?graph|vector.?index)
workflow-automation|(workflow|pipeline|orchestrat|automation|agent|job|scheduler|runbook|finalize)
observability-metrics|(observability|telemetry|metric|prometheus|telegraf|grafana|trace|log.?aggregation)
security-hardening|(hardening|security|sql.?injection|xss|csrf|secrets?|vulnerability|threat|owasp)
db-persistence|(dbcontext|entityframework|ef\s*core|repository|migration|postgres|sql|persistence)
ui-components|(react|component|mui|styled.?components|hook|tsx|view.?model|render|jsx?)
i18n-localization|(i18n|localiz|translation|locale|resource.?file|gettext|intl|language.?pack)
api-contracts|(api|endpoint|controller|contract|dto|schema|openapi|result<|http\s*(get|post|put|delete))
workflow-metrics|(wfi|vpr|uca|pfr|srr|pti|ptb|prb|friction|metric|rework|validation)
skill-system|(skill|skill.?rejection|capability.?routing|procedural.?knowledge|skill.?preflight)
preflight-gates|(preflight|gate|check|validation|guard|policy|lint|bdd.?gate)
domain-organization|(domain|ddd|bounded.?context|aggregate|ubiquitous.?language|domain.?model)
'@
    $rows = $rows -split "`r?`n"
    return @($rows | Where-Object { $_ } | ForEach-Object { $parts = $_.Split('|', 2); @{ name = $parts[0]; pattern = $parts[1] } })
}

function Test-CapabilityRuleMatch {
    param(
        [string]$Text,
        [object]$Rule
    )

    return $Text -match $Rule.pattern
}

function Get-CapabilitiesFromText {
    param([string]$Text)

    $capabilities = New-Object System.Collections.Generic.HashSet[string]
    $normalized = if ([string]::IsNullOrWhiteSpace($Text)) { '' } else { $Text.ToLowerInvariant() }

    foreach ($rule in (Get-CapabilityRules)) {
        if (Test-CapabilityRuleMatch -Text $normalized -Rule $rule) {
            [void]$capabilities.Add([string]$rule.name)
        }
    }

    return @($capabilities)
}

function Ensure-CapabilityAndLink {
    param(
        [object]$State,
        [string]$Domain,
        [string]$SourceId,
        [string]$Capability,
        [string]$Relation
    )

    $domainPart = if ([string]::IsNullOrWhiteSpace($Domain)) { 'general' } else { $Domain }
    $capabilityId = "capability:${domainPart}:$Capability"
    $capText = "capability=$Capability; domain=$domainPart; semantic=true"
    Add-Node -NodeMap $State.nodeMap -NodeList $State.nodes -Node (New-Node -Id $capabilityId -Type 'business_capability' -Title $Capability -Text $capText -Domain $domainPart -Tags @('capability') -Metadata @{ base_capability = $Capability; scoped_domain = $domainPart })
    Add-Edge -EdgeList $State.edges -From $SourceId -Relation $Relation -To $capabilityId -Metadata @{ source_domain = $domainPart; capability_domain = $domainPart; base_capability = $Capability }
}