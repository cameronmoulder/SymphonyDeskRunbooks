param(
    [string]$DisplayName,   # Display name of the group
    [string]$Alias,         # Alias portion before @domain
    [string]$IssueKey       # Jira ticket reference
)

Import-Module "C:\SymphonyDesk\Framework\SymphonyDeskFramework.psm1" -Force

Write-SDLog "Starting distribution group creation: $DisplayName"

# --------------------------------------------------------------------
# Load SymphonyDesk Config & Credentials
# --------------------------------------------------------------------
$sd     = Get-SDConfig -Customer "Contoso"
$cred   = Get-SDCredential -Secrets $sd.Secrets
$jira   = Connect-Jira -Config $sd.Config -Secrets $sd.Secrets

$mailDomain = $sd.Config.MailDomain
$groupOU    = $sd.Config.GroupOU

# --------------------------------------------------------------------
# Connect to Exchange On-Prem
# --------------------------------------------------------------------
Write-SDLog "Connecting to Exchange on-prem at $($sd.Config.ExchangeUri)"

$session = Connect-ExchangeOnPrem -ExchangeUri $sd.Config.ExchangeUri -Credential $cred

try {
    # Build group SMTP address
    $smtpAddress = "$Alias@$mailDomain"

    Write-SDLog "Creating distribution group '$DisplayName' with SMTP '$smtpAddress' in OU '$groupOU'"

    # ----------------------------------------------------------------
    # Create the Distribution Group
    # ----------------------------------------------------------------
    Invoke-Command -Session $session -ScriptBlock {
        param($DisplayName, $Alias, $smtp, $ou)
        New-DistributionGroup -Name $DisplayName -Alias $Alias -PrimarySmtpAddress $smtp -OrganizationalUnit $ou
    } -ArgumentList $DisplayName, $Alias, $smtpAddress, $groupOU

    Write-SDLog "Distribution group created successfully: $DisplayName"

    # ----------------------------------------------------------------
    # Jira Success Updates
    # ----------------------------------------------------------------
    Add-JiraComment -Jira $jira -IssueKey $IssueKey -Comment "Distribution Group **$DisplayName** created successfully."
    Set-JiraTransition -Jira $jira -IssueKey $IssueKey -TransitionName "Done"

    return "success"
}
catch {
    $err = $_.ToString()

    Write-SDLog "Distribution group creation failed: $err"

    Add-JiraComment -Jira $jira -IssueKey $IssueKey -Comment "❌ Distribution group creation failed: $err"
    Set-JiraTransition -Jira $jira -IssueKey $IssueKey -TransitionName "Failed"

    throw
}
finally {
    Remove-PSSession $session
}
