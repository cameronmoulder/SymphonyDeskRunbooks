param(
    [string]$DisplayName,
    [string]$UPN,
    
    # Optional HR/IT metadata
    [string]$FirstName,
    [string]$LastName,
    [string]$Alias,
    [string]$Department,
    [string]$Title,
    [string]$Office,
    [string]$ManagerUPN,

    # Optional toggles
    [string]$EnableArchive,
    [string]$AssignLicenses,

    # Jira reference
    [string]$IssueKey
)

Import-Module "C:\SymphonyDesk\Framework\SymphonyDeskFramework.psm1" -Force

Write-SDLog "Starting remote mailbox creation for $UPN"

# --------------------------------------------------------------------
# Load SymphonyDesk Config & Credentials
# --------------------------------------------------------------------
$sd     = Get-SDConfig -Customer "Contoso"
$cred   = Get-SDCredential -Secrets $sd.Secrets
$jira   = Connect-Jira -Config $sd.Config -Secrets $sd.Secrets

# AD Config
$domainController = $sd.Config.DomainController
$ouPath           = $sd.Config.DefaultOU
$mailDomain       = $sd.Config.MailDomain

# --------------------------------------------------------------------
# Ensure AD User Exists (Create if missing)
# --------------------------------------------------------------------
Write-SDLog "Checking if AD user exists for $UPN"

$adUser = Get-ADUser -Filter "UserPrincipalName -eq '$UPN'" -ErrorAction SilentlyContinue

if (-not $adUser) {
    Write-SDLog "AD user not found. Creating AD user for $UPN"

    $sam = $UPN.Split("@")[0]

    $userProps = @{
        Name              = $DisplayName
        DisplayName       = $DisplayName
        SamAccountName    = $sam
        UserPrincipalName = $UPN
        Path              = $ouPath
        Enabled           = $true
    }

    if ($FirstName)  { $userProps["GivenName"] = $FirstName }
    if ($LastName)   { $userProps["Surname"] = $LastName }
    if ($Title)      { $userProps["Title"] = $Title }
    if ($Department) { $userProps["Department"] = $Department }
    if ($Office)     { $userProps["Office"] = $Office }

    if ($ManagerUPN) {
        Write-SDLog "Resolving manager UPN '$ManagerUPN'"
        $managerDN = Get-ADUser -Filter "UserPrincipalName -eq '$ManagerUPN'" |
            Select-Object -ExpandProperty DistinguishedName -ErrorAction SilentlyContinue

        if ($managerDN) {
            Write-SDLog "Manager identified: $managerDN"
            $userProps["Manager"] = $managerDN
        }
        else {
            Write-SDLog "Manager UPN '$ManagerUPN' not found. Skipping."
        }
    }

    try {
        New-ADUser @userProps
        Write-SDLog "AD user created for $UPN"
    }
    catch {
        Write-SDLog "Failed to create AD user: $_"
        Add-JiraComment -Jira $jira -IssueKey $IssueKey -Comment "❌ Failed to create AD user: $_"
        Set-JiraTransition -Jira $jira -IssueKey $IssueKey -TransitionName "Failed"
        throw
    }
}
else {
    Write-SDLog "AD user already exists. Skipping AD creation."
}

# --------------------------------------------------------------------
# Connect to On-Prem Exchange
# --------------------------------------------------------------------
Write-SDLog "Connecting to Exchange on-prem at $($sd.Config.ExchangeUri)"

$session = Connect-ExchangeOnPrem -ExchangeUri $sd.Config.ExchangeUri -Credential $cred

# --------------------------------------------------------------------
# Create the Remote Mailbox
# --------------------------------------------------------------------
try {
    Write-SDLog "Enabling remote mailbox for $UPN"

    $routing = "$($UPN.Split('@')[0])@$($sd.Config.RemoteRoutingDomain)"  # e.g. user@tenant.mail.onmicrosoft.com

    Enable-RemoteMailbox -Identity $UPN -RemoteRoutingAddress $routing
    Write-SDLog "Remote mailbox enabled with routing address $routing"

    # ----------------------------------------------------------------
    # Optional: Enable Archive Mailbox
    # ----------------------------------------------------------------
    if ($EnableArchive -eq "true") {
        Write-SDLog "Enabling archive mailbox for $UPN"
        Enable-Mailbox -Identity $UPN -Archive
    }

    # ----------------------------------------------------------------
    # Optional: Assign Microsoft 365 Licenses
    # ----------------------------------------------------------------
    if ($AssignLicenses -eq "true") {
        Write-SDLog "Assigning Microsoft 365 licenses for $UPN"
        Assign-SDLicenses -UPN $UPN -Config $sd.Config -Secrets $sd.Secrets
    }

    # ----------------------------------------------------------------
    # JIRA SUCCESS
    # ----------------------------------------------------------------
    Add-JiraComment -Jira $jira -IssueKey $IssueKey -Comment "Mailbox created successfully for **$UPN**."
    Set-JiraTransition -Jira $jira -IssueKey $IssueKey -TransitionName "Done"

    Write-SDLog "Remote mailbox successfully created for $UPN"

    return "success"
}
catch {
    Write-SDLog "Remote mailbox creation failed: $_"
    Add-JiraComment -Jira $jira -IssueKey $IssueKey -Comment "❌ Remote mailbox creation failed: $_"
    Set-JiraTransition -Jira $jira -IssueKey $IssueKey -TransitionName "Failed"
    throw
}
finally {
    Remove-PSSession $session
}
