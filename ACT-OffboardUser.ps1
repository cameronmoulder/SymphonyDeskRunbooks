param(
    [string]$UPN,            # The user to offboard
    [string]$IssueKey,       # Jira ticket reference

    # Optional forwarding target UPN
    [string]$ForwardTo
)

Import-Module "C:\SymphonyDesk\Framework\SymphonyDeskFramework.psm1" -Force

Write-SDLog "Starting offboarding for $UPN"

# --------------------------------------------------------------------
# Load SymphonyDesk Config & Credentials
# --------------------------------------------------------------------
$sd       = Get-SDConfig -Customer "Contoso"
$cred     = Get-SDCredential -Secrets $sd.Secrets
$jira     = Connect-Jira -Config $sd.Config -Secrets $sd.Secrets

$domainController = $sd.Config.DomainController
$exchangeUri      = $sd.Config.ExchangeUri

# --------------------------------------------------------------------
# Connect to AD
# --------------------------------------------------------------------
Write-SDLog "Connecting to Domain Controller $domainController"

$adSession = New-PSSession -ComputerName $domainController -Credential $cred
Invoke-Command -Session $adSession -ScriptBlock { Import-Module ActiveDirectory }

Write-SDLog "Connected to Active Directory"

# --------------------------------------------------------------------
# Connect to Exchange
# --------------------------------------------------------------------
Write-SDLog "Connecting to Exchange at $exchangeUri"

$exSession = Connect-ExchangeOnPrem -ExchangeUri $exchangeUri -Credential $cred

# --------------------------------------------------------------------
# Begin Offboarding
# --------------------------------------------------------------------
try {

    # -------------------------
    # 1. Reset Password
    # -------------------------
    Write-SDLog "Resetting password for $UPN"

    Invoke-Command -Session $adSession -ScriptBlock {
        param($UPN)
        $user = Get-ADUser -Filter "UserPrincipalName -eq '$UPN'" -Properties *
        if ($null -eq $user) { throw "User not found" }

        Set-ADAccountPassword -Identity $user.DistinguishedName -Reset -NewPassword (ConvertTo-SecureString "Offboarded123!" -AsPlainText -Force)
    } -ArgumentList $UPN

    Write-SDLog "Password reset complete"


    # -------------------------
    # 2. Remove User from ALL Groups
    # -------------------------
    Write-SDLog "Removing AD group memberships"

    Invoke-Command -Session $adSession -ScriptBlock {
        param($UPN)

        $user = Get-ADUser -Filter "UserPrincipalName -eq '$UPN'" -Properties MemberOf
        foreach ($group in $user.MemberOf) {
            Remove-ADGroupMember -Identity $group -Members $user -Confirm:$false
        }
    } -ArgumentList $UPN

    Write-SDLog "Group memberships removed"


    # -------------------------
    # 3. Disable AD Account
    # -------------------------
    Write-SDLog "Disabling AD account"

    Invoke-Command -Session $adSession -ScriptBlock {
        param($UPN)
        Disable-ADAccount -Identity (Get-ADUser -Filter "UserPrincipalName -eq '$UPN'").DistinguishedName
    } -ArgumentList $UPN

    Write-SDLog "Account disabled"


    # -------------------------
    # 4. Kill Active Sessions (Azure AD / Hybrid)
    # -------------------------
    Write-SDLog "Revoking all active Azure AD sessions"

    try {
        Revoke-AzureADUserSession -UPN $UPN
        Write-SDLog "Sessions revoked successfully"
    }
    catch {
        Write-SDLog "Azure session revocation failed (non-fatal): $_"
    }


    # -------------------------
    # 5. Optional: Mailbox Forwarding
    # -------------------------
    if ($ForwardTo) {
        Write-SDLog "Enabling forwarding to $ForwardTo"

        Invoke-Command -Session $exSession -ScriptBlock {
            param($UPN, $ForwardTo)
            Set-Mailbox -Identity $UPN -ForwardingSMTPAddress $ForwardTo -DeliverToMailboxAndForward $false
        } -ArgumentList $UPN, $ForwardTo

        Write-SDLog "Mailbox forwarding enabled"
    }


    # -------------------------
    # Jira Success Updates
    # -------------------------
    Add-JiraComment    -Jira $jira -IssueKey $IssueKey -Comment "User **$UPN** offboarding completed successfully."
    Set-JiraTransition -Jira $jira -IssueKey $IssueKey -TransitionName "Done"

    Write-SDLog "Offboarding workflow complete for $UPN"
    return "success"
}
catch {
    $err = $_.ToString()
    Write-SDLog "Offboarding failed: $err"

    Add-JiraComment    -Jira $jira -IssueKey $IssueKey -Comment "❌ Offboarding failed for $UPN : $err"
    Set-JiraTransition -Jira $jira -IssueKey $IssueKey -TransitionName "Failed"

    throw
}
finally {
    Remove-PSSession $adSession
    Remove-PSSession $exSession
}
