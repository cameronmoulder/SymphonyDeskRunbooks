param(
    [string]$DisplayName,
    [string]$GroupAlias,       # Optional — used if mail-enabled
    [string]$GroupType = "Security",   # Security, Distribution, MailSecurity
    [string]$Description,
    [string]$IssueKey
)

Import-Module "C:\SymphonyDesk\Framework\SymphonyDeskFramework.psm1" -Force

Write-SDLog "Starting group creation for '$DisplayName'"

# Load config + secrets
$sd = Get-SDConfig -Customer "Contoso"
$jira = Connect-Jira -Config $sd.Config -Secrets $sd.Secrets
$cred = Get-SDCredential -Secrets $sd.Secrets

$OU = $sd.Config.GroupOU
$MailDomain = $sd.Config.MailDomain

# Connect to AD
Write-SDLog "Connecting to domain controller $($sd.Config.DomainController)"
$session = New-PSSession -ComputerName $sd.Config.DomainController -Credential $cred
Invoke-Command -Session $session -ScriptBlock { Import-Module ActiveDirectory }

Write-SDLog "Connected to Active Directory"

try {
    # Build parameters for New-ADGroup
    $params = @{
        Name        = $DisplayName
        GroupScope  = "Global"
        Path        = $OU
    }

    if ($Description) { $params["Description"] = $Description }

    Write-SDLog "Creating AD group '$DisplayName'"

    # Create the AD group
    Invoke-Command -Session $session -ScriptBlock {
        param($p)
        New-ADGroup @p -GroupCategory Security
    } -ArgumentList $params

    Write-SDLog "AD Group '$DisplayName' created successfully"

    # Optional mail-enablement
    if ($GroupType -in @("Distribution", "MailSecurity")) {

        Write-SDLog "Mail-enabling group via Exchange for $DisplayName"

        Invoke-Command -Session $session -ScriptBlock {
            param($Name, $Alias, $MailDomain)
            Enable-DistributionGroup -Identity $Name -Alias $Alias -PrimarySmtpAddress "$Alias@$MailDomain"
        } -ArgumentList $DisplayName, $GroupAlias, $MailDomain

        Write-SDLog "Group mail-enabled successfully"
    }

    # Jira updates
    Add-JiraComment -Jira $jira -IssueKey $IssueKey -Comment "Group '$DisplayName' created successfully."
    Set-JiraTransition -Jira $jira -IssueKey $IssueKey -TransitionName "Done"

    return "success"
}
catch {
    Write-SDLog "Group creation failed: $_"
    Add-JiraComment -Jira $jira -IssueKey $IssueKey -Comment "Automation failed. Manual investigation is required."
    Set-JiraTransition -Jira $jira -IssueKey $IssueKey -TransitionName "Failed"
    throw
}
finally {
    Remove-PSSession $session
}
