param(
    [Parameter(Mandatory=$true)]
    [string]$UPN,

    [string]$IssueKey
)

Import-Module "C:\SymphonyDesk\Framework\SymphonyDeskFramework.psm1" -Force

Write-SDLog "Starting MFA reset for $UPN"

# Load Config
$sd    = Get-SDConfig -Customer "Contoso"
$secrets = $sd.Secrets
$jira = Connect-Jira -Config $sd.Config -Secrets $secrets

# Connect to MS Graph
Write-SDLog "Connecting to Microsoft Graph (MFA Reset Scope)"
Connect-MgGraph -ClientId $secrets.AzureApp.ClientId `
                -TenantId $sd.Config.TenantId `
                -CertificateThumbprint $secrets.AzureApp.Thumbprint `
                -NoWelcome

Select-MgProfile "beta"

try {
    Write-SDLog "Locating user in Microsoft Graph"

    $user = Get-MgUser -Filter "userPrincipalName eq '$UPN'"

    if (-not $user) {
        throw "User not found in Azure AD: $UPN"
    }

    Write-SDLog "Clearing MFA methods for $UPN"

    # Remove all registered authentication methods
    $methods = Get-MgUserAuthenticationMethod -UserId $user.Id

    foreach ($m in $methods) {
        try {
            Remove-MgUserAuthenticationMethod -UserId $user.Id -AuthenticationMethodId $m.Id -ErrorAction Stop
            Write-SDLog "Removed MFA method: $($m.Id)"
        }
        catch {
            Write-SDLog "Failed to remove method $($m.Id): $_"
        }
    }

    Write-SDLog "Revoking refresh tokens"
    Revoke-MgUserSignInSession -UserId $user.Id

    Write-SDLog "Successfully reset MFA for $UPN"

    if ($IssueKey) {
        Add-JiraComment -Jira $jira -IssueKey $IssueKey -Comment "MFA reset completed for **$UPN**. All authentication methods removed and sessions revoked."
        Set-JiraTransition -Jira $jira -IssueKey $IssueKey -TransitionName "Done"
    }

    return @{
        status  = "success"
        message = "MFA reset completed for $UPN"
    }
}
catch {
    Write-SDLog "MFA reset failed: $_"

    if ($IssueKey) {
        Add-JiraComment -Jira $jira -IssueKey $IssueKey -Comment "MFA reset **FAILED** for $UPN. Error: $($_.Exception.Message)"
        Set-JiraTransition -Jira $jira -IssueKey $IssueKey -TransitionName "Failed"
    }

    throw
}
finally {
    Disconnect-MgGraph | Out-Null
}
