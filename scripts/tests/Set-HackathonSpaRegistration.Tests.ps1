#Requires -Version 5.1
$ErrorActionPreference = 'Stop'
$registrationScript = Join-Path (Split-Path $PSScriptRoot -Parent) 'Set-HackathonSpaRegistration.ps1'
$callbackScript = Join-Path (Split-Path $PSScriptRoot -Parent) 'Add-HackathonSpaCallback.ps1'
$tenantId = '11111111-1111-1111-1111-111111111111'
$clientId = '22222222-2222-2222-2222-222222222222'

function Assert {
    param([bool] $Condition, [string] $Message)
    if (-not $Condition) { throw $Message }
}

function Assert-Fails {
    param([scriptblock] $Action, [string] $Expected)
    $message = ''
    try { & $Action | Out-Null }
    catch { $message = $_.Exception.Message }
    Assert ($message -like "*$Expected*") "Expected '$Expected'; got '$message'."
}

function Reset-State {
    $script:state = @{
        TenantId = $tenantId
        ClientId = $clientId
        App = $null
        Principal = $null
        Grants = @()
        Calls = @()
        FailMethod = ''
        CliError = ''
        ResourceAliases = @('https://ai.azure.com', 'https://ai.azure.com/')
        AlternateResource = $null
        CmdLauncher = $false
        PaginateResource = $false
        FailPrincipalLookup = $false
        FailConsent = $false
        LockEnvOnAppCreate = $null
        EnvironmentFileLock = $null
        Resource = @{
            id = 'foundry-object'
            appId = '33333333-3333-3333-3333-333333333333'
            oauth2PermissionScopes = @(@{
                id = '44444444-4444-4444-4444-444444444444'
                value = 'user_impersonation'
                isEnabled = $true
            })
        }
    }
    $global:HackathonSpaTestState = $script:state
}

function Get-Command {
    [CmdletBinding()]
    param([string] $Name)

    if ($Name -eq 'az' -and $global:HackathonSpaTestState.CmdLauncher) {
        return [pscustomobject] @{ Source = 'C:\Azure CLI\az.cmd' }
    }
    Microsoft.PowerShell.Core\Get-Command -Name $Name
}

# All Azure CLI calls are intercepted; these tests cannot access a live tenant.
function az {
    $global:LASTEXITCODE = 0
    $state = $global:HackathonSpaTestState
    $arguments = @($args)
    if ($arguments[0] -eq 'account') {
        return (@{ tenantId = $state.TenantId } | ConvertTo-Json)
    }
    Assert ($arguments[0] -eq 'rest') 'Unexpected Azure CLI command.'
    $method = $arguments[[Array]::IndexOf($arguments, '--method') + 1]
    $cliUrl = $arguments[[Array]::IndexOf($arguments, '--url') + 1]
    if ($state.CmdLauncher) {
        Assert ($cliUrl.StartsWith('"') -and $cliUrl.EndsWith('"')) 'az.cmd received an unquoted Graph URL.'
        $cliUrl = $cliUrl.Substring(1, $cliUrl.Length - 2)
    }
    else {
        Assert (-not $cliUrl.StartsWith('"')) 'Literal quotes were passed to a non-CMD launcher.'
    }
    $url = [Uri]::UnescapeDataString($cliUrl)
    $bodyIndex = [Array]::IndexOf($arguments, '--body')
    $body = $null
    $bodyFile = $null
    if ($bodyIndex -ge 0) {
        $bodyFile = $arguments[$bodyIndex + 1].Substring(1)
        $body = Get-Content -LiteralPath $bodyFile -Raw | ConvertFrom-Json
    }
    $state.Calls += @{ Method = $method; Url = $url; BodyFile = $bodyFile }
    if ($method -eq $state.FailMethod) {
        $global:LASTEXITCODE = 1
        if ($state.CliError) { Write-Error $state.CliError }
        return
    }
    if (($state.FailPrincipalLookup -and $url -match '/servicePrincipals\?\$filter=appId') -or
        ($state.FailConsent -and $method -eq 'POST' -and $url -match '/oauth2PermissionGrants$')) {
        $global:LASTEXITCODE = 1
        return
    }
    $result = $null
    switch -Regex ($url) {
        '/servicePrincipals\?\$filter=servicePrincipalNames' {
            if ($url -match '\bor\b') {
                $global:LASTEXITCODE = 1
                Write-Error 'Request_UnsupportedQuery: Unsupported Query.'
                return
            }
            $alias = [regex]::Match($url, "eq '(https://ai\.azure\.com/?)'").Groups[1].Value
            Assert ($alias -and $url.EndsWith("servicePrincipalNames/any(n:n eq '$alias')")) 'Unsupported service-principal query.'
            $result = @{ value = @() }
            if ($alias -in $state.ResourceAliases) {
                $result.value = @($state.Resource)
                if ($alias.EndsWith('/') -and $state.AlternateResource) {
                    $result.value = @($state.AlternateResource)
                }
            }
            if ($state.PaginateResource) {
                $result.value = @()
                $result['@odata.nextLink'] = 'https://graph.microsoft.com/v1.0/servicePrincipals?$skiptoken=page-2&$top=1'
            }
            break
        }
        '/servicePrincipals\?\$skiptoken=page-2&\$top=1$' {
            $result = @{ value = @($state.Resource) }; break
        }
        '/applications\?\$filter=displayName' {
            $result = @{ value = @() }
            if ($state.App) { $result.value = @($state.App) }
            break
        }
        '/applications$' {
            Assert ($method -eq 'POST') 'Expected application creation.'
            $body | Add-Member -NotePropertyName id -NotePropertyValue 'app-object'
            $body | Add-Member -NotePropertyName appId -NotePropertyValue $state.ClientId
            $body | Add-Member -NotePropertyName passwordCredentials -NotePropertyValue @()
            $body | Add-Member -NotePropertyName keyCredentials -NotePropertyValue @()
            $state.App = $body
            if ($state.LockEnvOnAppCreate) {
                $state.EnvironmentFileLock = [IO.File]::Open($state.LockEnvOnAppCreate,
                    [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::Read)
            }
            $result = $body; break
        }
        '/applications[/\(]' {
            Assert ($null -ne $state.App) 'No application to read/update.'
            if ($method -eq 'PATCH') {
                $state.App.spa = $body.spa
                $state.App.requiredResourceAccess = $body.requiredResourceAccess
            }
            else { $result = $state.App }
            break
        }
        '/servicePrincipals\?\$filter=appId' {
            $result = @{ value = @() }
            if ($state.Principal) { $result.value = @($state.Principal) }
            break
        }
        '/servicePrincipals$' {
            Assert ($method -eq 'POST') 'Expected service principal creation.'
            $state.Principal = @{ id = 'client-object'; appId = $body.appId }
            $result = $state.Principal; break
        }
        '/servicePrincipals\(appId=' {
            $result = $state.Principal; break
        }
        '/oauth2PermissionGrants\?' {
            $result = @{ value = $state.Grants }; break
        }
        '/oauth2PermissionGrants$' {
            $body | Add-Member -NotePropertyName id -NotePropertyValue 'grant-object'
            $state.Grants += $body
            $result = $body; break
        }
        '/oauth2PermissionGrants/grant-object$' {
            $state.Grants[0].scope = $body.scope; break
        }
        default { throw "Unexpected Graph request: $method $url" }
    }
    if ($null -ne $result) { $result | ConvertTo-Json -Depth 30 }
}

Reset-State
& $registrationScript -TenantId $tenantId -DisplayName 'Preview' -GrantAdminConsent -WhatIf
Assert ($script:state.Calls.Count -eq 0) 'WhatIf reached Graph.'
& $callbackScript -TenantId $tenantId -ClientId $clientId -FabricEndpoint 'https://app.example/' -WhatIf
Assert ($script:state.Calls.Count -eq 0) 'Callback WhatIf reached Graph.'
$result = & $registrationScript -TenantId $tenantId -DisplayName "Event's SPA" -GrantAdminConsent
Assert ($result.ClientId -eq $clientId -and $result.AdminConsentVerified) 'Creation/consent was not verified.'
Assert ($script:state.App.signInAudience -eq 'AzureADMyOrg') 'Registration is not single tenant.'
Assert (@($script:state.App.spa.redirectUris).Count -eq 0) 'Creation invented a callback.'
Assert (-not $script:state.App.web.implicitGrantSettings.enableAccessTokenIssuance) 'Implicit access tokens enabled.'
Assert (-not $script:state.App.web.implicitGrantSettings.enableIdTokenIssuance) 'Implicit ID tokens enabled.'
Assert (@($script:state.App.passwordCredentials).Count -eq 0) 'A secret was created.'
Assert ($script:state.Grants[0].clientId -eq 'client-object') 'Consent used an app ID instead of an object ID.'
Assert ($script:state.Grants[0].scope -eq 'user_impersonation') 'An unrelated scope was granted.'

$script:state.App.requiredResourceAccess += [pscustomobject] @{
    resourceAppId = 'other-api'
    resourceAccess = @([pscustomobject] @{ id = 'other-scope'; type = 'Scope' })
}
$script:state.App.requiredResourceAccess[0].resourceAccess = @()
$script:state.Grants[0].scope = 'existing_scope'
$result = & $registrationScript -TenantId $tenantId -ClientId $clientId `
    -RedirectUri @('https://group-one.example/', 'https://group-two.example/') -GrantAdminConsent
Assert ($result.RedirectUris.Count -eq 2) 'Callbacks were not appended.'
Assert ($script:state.App.requiredResourceAccess[1].resourceAccess[0].id -eq 'other-scope') 'An unrelated permission was lost.'
Assert ($script:state.App.requiredResourceAccess[0].resourceAccess.Count -eq 1) 'The Foundry scope was not restored.'
Assert ($script:state.Grants[0].scope -eq 'existing_scope user_impersonation') 'Existing consent was lost.'

$result = & $registrationScript -TenantId $tenantId -ClientId $clientId `
    -RedirectUri @('https://group-two.example/', 'https://group-three.example/') -GrantAdminConsent
Assert ($result.RedirectUris.Count -eq 3) 'Update duplicated or lost callbacks.'
$result = & $callbackScript -TenantId $tenantId -ClientId $clientId -FabricEndpoint 'https://group-four.example/dashboard'
Assert ('https://group-four.example/' -cin $result.RedirectUris) 'The callback did not use the hosting root.'
Assert ($result.RedirectUris.Count -eq 4 -and -not $result.AdminConsentVerified) 'Callback update changed consent or lost callbacks.'
$result = & $callbackScript -TenantId $tenantId -ClientId $clientId -FabricEndpoint 'https://group-four.example/'
Assert ($result.RedirectUris.Count -eq 4) 'Callback rerun duplicated the same origin.'
Assert (@($script:state.Calls | Where-Object { $_.Method -eq 'POST' -and $_.Url -match '/applications$' }).Count -eq 1) 'Rerun created another app.'
Assert (@($script:state.Calls | Where-Object { $_.Method -eq 'POST' -and $_.Url -match '/servicePrincipals$' }).Count -eq 1) 'Rerun created another service principal.'
Assert ($script:state.Grants.Count -eq 1) 'Rerun duplicated consent.'
Assert-Fails { & $registrationScript -TenantId $tenantId -DisplayName "Event's SPA" } 'already exists'
foreach ($property in @('signInAudience', 'isFallbackPublicClient', 'passwordCredentials', 'keyCredentials')) {
    $oldValue = $script:state.App.$property
    switch ($property) {
        'signInAudience' { $script:state.App.$property = 'AzureADMultipleOrgs' }
        'isFallbackPublicClient' { $script:state.App.$property = $true }
        default { $script:state.App.$property = @([pscustomobject] @{ keyId = 'credential' }) }
    }
    Assert-Fails { & $registrationScript -TenantId $tenantId -ClientId $clientId } 'single-tenant'
    $script:state.App.$property = $oldValue
}
Assert (@($script:state.Calls | Where-Object { $_.BodyFile -and (Test-Path -LiteralPath $_.BodyFile) }).Count -eq 0) 'Temporary body files were left behind.'

Reset-State
foreach ($invalid in @(
    'http://group.example/', 'https://*.example/', 'https://group.example/auth/relay.html',
    'https://group.example/?code=test', 'https://group.example/#fragment',
    'https://user:password@group.example/', 'https://app.fabric.microsoft.com/',
    'https://app.powerbi.com/', 'https://api.fabric.microsoft.com/'
)) {
    Assert-Fails { & $registrationScript -TenantId $tenantId -DisplayName 'Test' -RedirectUri $invalid } 'Invalid callback'
}
foreach ($invalid in @(
    'http://group.example/', 'https://*.example/', 'https://app.fabric.microsoft.com/groups/workspace',
    'https://app.powerbi.com/', 'https://api.fabric.microsoft.com/v1/workspaces',
    'https://group.example/?code=test', 'https://group.example/#fragment',
    'https://user:password@group.example/'
)) {
    Assert-Fails { & $callbackScript -TenantId $tenantId -ClientId $clientId -FabricEndpoint $invalid } 'hosting endpoint'
}
Assert ($script:state.Calls.Count -eq 0) 'Invalid inputs reached Graph.'
$script:state.TenantId = '55555555-5555-5555-5555-555555555555'
Assert-Fails { & $registrationScript -TenantId $tenantId -DisplayName 'Test' } 'Sign into the requested tenant'
Assert ($script:state.Calls.Count -eq 0) 'Wrong-tenant invocation reached Graph.'
Reset-State
$script:state.Resource.oauth2PermissionScopes[0].isEnabled = $false
Assert-Fails { & $registrationScript -TenantId $tenantId -DisplayName 'Test' } 'enabled user_impersonation'
Assert ($null -eq $script:state.App) 'A missing scope did not stop creation.'
Reset-State
$result = & $registrationScript -TenantId $tenantId -DisplayName 'No tenant-wide consent'
Assert (-not $result.AdminConsentVerified -and $script:state.Grants.Count -eq 0) 'Consent was not opt-in.'
$script:state.FailMethod = 'PATCH'
Assert-Fails { & $registrationScript -TenantId $tenantId -ClientId $clientId -RedirectUri 'https://group.example/' } 'Azure CLI failed'
Assert (@($script:state.Calls | Where-Object { $_.BodyFile -and (Test-Path -LiteralPath $_.BodyFile) }).Count -eq 0) 'A failed request left a body file.'
Write-Host 'PASS: SPA creation, additive/idempotent updates, optional targeted consent, WhatIf, unsafe-input rejection and failure cleanup.'

foreach ($alias in @('https://ai.azure.com', 'https://ai.azure.com/')) {
    Reset-State
    $script:state.ResourceAliases = @($alias)
    $result = & $registrationScript -TenantId $tenantId -DisplayName 'Single Foundry audience'
    Assert ($result.ClientId -eq $clientId) "Foundry discovery failed for $alias."
}
Reset-State
$script:state.ResourceAliases = @()
Assert-Fails { & $registrationScript -TenantId $tenantId -DisplayName 'No Foundry API' } 'found 0'
Assert ($null -eq $script:state.App) 'A missing Foundry API did not stop creation.'
Reset-State
$script:state.AlternateResource = @{ id = 'different-foundry-object' }
Assert-Fails { & $registrationScript -TenantId $tenantId -DisplayName 'Ambiguous Foundry API' } 'found 2'
Assert ($null -eq $script:state.App) 'Distinct Foundry principals were silently combined.'
Reset-State
$script:state.FailMethod = 'POST'
$script:state.CliError = 'ERROR: Request_BadRequest; request-id: test-request-123'
Assert-Fails {
    & $registrationScript -TenantId $tenantId -DisplayName 'CLI diagnostics'
} 'Microsoft Graph POST /v1.0/applications*Request_BadRequest*test-request-123'
Assert (@($script:state.Calls | Where-Object { $_.BodyFile -and (Test-Path -LiteralPath $_.BodyFile) }).Count -eq 0) 'Captured CLI errors prevented request-file cleanup.'
Write-Host 'PASS: Supported exact Foundry filters, audience aliases, duplicate/ambiguous principals, and CLI operation/error/request-ID diagnostics.'

Reset-State
$script:state.CmdLauncher = $true
$script:state.PaginateResource = $true
$result = & $registrationScript -TenantId $tenantId -DisplayName 'Windows CLI quoting' -GrantAdminConsent
Assert ($result.AdminConsentVerified) 'CMD launcher quoting prevented creation, consent or alternate-key read-back.'
$result = & $registrationScript -TenantId $tenantId -ClientId $clientId -RedirectUri 'https://windows.example/'
Assert ('https://windows.example/' -cin $result.RedirectUris -and
    @($script:state.Calls | Where-Object { $_.Method -eq 'POST' -and $_.Url -match '/applications$' }).Count -eq 1) 'CMD launcher recovery created another registration or lost callbacks.'
Assert (@($script:state.Calls | Where-Object { $_.Url -match '\$skiptoken=page-2&\$top=1' }).Count -gt 0) 'CMD launcher pagination was not exercised.'
Write-Host 'PASS: CMD-launcher URL quoting protects alternate-key parentheses and paginated query separators during creation and recovery.'

$envFile = Join-Path ([IO.Path]::GetTempPath()) ("hackathon SPA " + [guid]::NewGuid().ToString('N') + '.env')
$envParameters = @{ TenantId = $tenantId; EnvFile = $envFile; GrantAdminConsent = $true }
$envText = @"
# Preserve workspace and group settings.
AZURE_TENANT_ID=$tenantId
FABRIC_WORKSPACE_ID=55555555-5555-5555-5555-555555555555
BUILDER_SECURITY_GROUP_OBJECT_ID=66666666-6666-6666-6666-666666666666
EVENT_SPA_DISPLAY_NAME=Event's SPA from env
  EVENT_SPA_CLIENT_ID=
"@
function Write-TestEnvironment {
    param([string] $Text = $envText)
    [IO.File]::WriteAllText($envFile, $Text, [Text.UTF8Encoding]::new($false))
}
try {
    Reset-State
    Write-TestEnvironment
    & $registrationScript @envParameters -WhatIf
    Assert ($script:state.Calls.Count -eq 0 -and
        (Get-Content -LiteralPath $envFile -Raw) -eq $envText) 'SPA preview reached Graph or changed settings.'
    $result = & $registrationScript @envParameters
    $savedText = Get-Content -LiteralPath $envFile -Raw
    $savedSettings = $savedText | ConvertFrom-StringData
    Assert ($result.ClientId -eq $clientId -and $result.AdminConsentVerified -and
        $script:state.App.displayName -eq "Event's SPA from env") 'SPA name was not read from the environment or required consent was not verified.'
    Assert ($savedSettings.EVENT_SPA_CLIENT_ID -eq $clientId -and
        $savedSettings.FABRIC_WORKSPACE_ID -eq '55555555-5555-5555-5555-555555555555' -and
        $savedSettings.BUILDER_SECURITY_GROUP_OBJECT_ID -eq '66666666-6666-6666-6666-666666666666' -and
        $savedText.Contains('# Preserve workspace and group settings.')) 'Saving the client ID disturbed existing settings or comments.'
    $callsBeforePreview = $script:state.Calls.Count
    & $registrationScript @envParameters -WhatIf
    Assert ($script:state.Calls.Count -eq $callsBeforePreview -and
        (Get-Content -LiteralPath $envFile -Raw) -eq $savedText) 'A saved-ID SPA preview reached Graph or changed settings.'
    $result = & $registrationScript @envParameters
    Assert ($result.AdminConsentVerified -and $script:state.Grants.Count -eq 1 -and
        @($script:state.Calls | Where-Object { $_.Method -eq 'POST' -and $_.Url -match '/applications$' }).Count -eq 1 -and
        @($script:state.Calls | Where-Object { $_.Method -eq 'POST' -and $_.Url -match '/servicePrincipals$' }).Count -eq 1) 'A saved-ID rerun duplicated the registration, principal or consent.'

    foreach ($failure in @('FailPrincipalLookup', 'FailConsent')) {
        Reset-State
        Write-TestEnvironment ($envText -replace '(?m)^[ \t]*EVENT_SPA_CLIENT_ID=.*$', '')
        $script:state[$failure] = $true
        Assert-Fails { & $registrationScript @envParameters } 'Azure CLI failed'
        Assert (((Get-Content -LiteralPath $envFile -Raw | ConvertFrom-StringData).EVENT_SPA_CLIENT_ID) -eq $clientId) 'A partial SPA setup failure lost the new client ID.'
        $script:state[$failure] = $false
        $result = & $registrationScript @envParameters
        Assert ($result.AdminConsentVerified -and
            @($script:state.Calls | Where-Object { $_.Method -eq 'POST' -and $_.Url -match '/applications$' }).Count -eq 1) 'Recovery after a principal/consent failure created another registration or omitted consent.'
    }

    Reset-State
    Write-TestEnvironment
    $script:state.LockEnvOnAppCreate = $envFile
    try {
        Assert-Fails { & $registrationScript @envParameters } "EVENT_SPA_CLIENT_ID=$clientId"
    }
    finally {
        if ($script:state.EnvironmentFileLock) { $script:state.EnvironmentFileLock.Dispose() }
    }
    Assert ($null -ne $script:state.App -and $null -eq $script:state.Principal -and
        $script:state.Grants.Count -eq 0) 'Failure to save the real client ID continued setting up principal/consent.'
    Write-TestEnvironment ($envText -replace 'EVENT_SPA_CLIENT_ID=', "EVENT_SPA_CLIENT_ID=$clientId")
    $result = & $registrationScript @envParameters
    Assert ($result.AdminConsentVerified -and
        @($script:state.Calls | Where-Object { $_.Method -eq 'POST' -and $_.Url -match '/applications$' }).Count -eq 1) 'Manual client-ID recovery duplicated the registration.'

    Reset-State
    foreach ($invalidClientId in @('not-a-guid', '00000000-0000-0000-0000-000000000000')) {
        Write-TestEnvironment ($envText -replace 'EVENT_SPA_CLIENT_ID=', "EVENT_SPA_CLIENT_ID=$invalidClientId")
        Assert-Fails { & $registrationScript @envParameters } 'Set EVENT_SPA_CLIENT_ID'
    }
    foreach ($invalidName in @('', '<EVENT_SPA_DISPLAY_NAME>')) {
        Write-TestEnvironment ($envText -replace "Event's SPA from env", $invalidName)
        Assert-Fails { & $registrationScript @envParameters } 'Set EVENT_SPA_DISPLAY_NAME'
    }
    Write-TestEnvironment ($envText -replace $tenantId, '77777777-7777-7777-7777-777777777777')
    Assert-Fails { & $registrationScript @envParameters } 'environment file tenant must match'
    Assert ($script:state.Calls.Count -eq 0) 'Invalid SPA environment settings reached Graph.'
    Assert (@($script:state.Calls | Where-Object { $_.BodyFile -and (Test-Path -LiteralPath $_.BodyFile) }).Count -eq 0) 'SPA environment setup left a request body file.'
    Write-Host 'PASS: Environment SPA name, automatic client-ID persistence/reuse, required consent flow, safe previews and principal/consent/file-write recovery.'
}
finally {
    Remove-Item -LiteralPath $envFile -Force
}
