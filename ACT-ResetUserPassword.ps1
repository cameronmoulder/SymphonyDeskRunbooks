param(
    [Parameter(Mandatory=$true)]
    [string]$UPN,

    [Parameter(Mandatory=$true)]
    [string]$NewPassword,

    [string]$IssueKey
)

Import-Module "C:\SymphonyDesk\Framework\SymphonyDeskFramework.psm1" -Force

Write-SDLog "Starting password reset for $UPN"

# Load Customer Config
$sd = Get-SDConfig -Customer "Contoso"
$cred = Get-SDCredential -Secrets $sd.Secrets
$jira = Connect-Jira -Config $sd.Config -Secrets $sd.Secrets

$domainController = $sd.Config.DomainController

Write-SDLog "Connecting to domain controller: $domainController"

# Start PSSession to AD
$session = New-PSSession -ComputerName $domainController -Credential $cred
Invoke-Command -Session $session -ScriptBlock {
    Import-Module ActiveDirectory
}

try {
    Write-SDLog "Attempting password reset for $UPN"

    Invoke-Command -Session $session -ScriptBlock {
        param($UPN, $Password)
        Set-ADAccountPassword -Identity $UPN -Reset -NewPassword (ConvertTo-SecureString $Password -AsPlainText -Force)
        Set-ADUser -Identity $UPN -ChangePasswordAtLogon $true
    } -ArgumentList $UPN, $NewPassword

    Write-SDLog "Password successfully reset for $UPN"

    if ($IssueKey) {
        Add-JiraComment -Jira $jira -IssueKey $IssueKey -Comment "Password reset completed successfully for **$UPN**."
        Set-JiraTransition -Jira $jira -IssueKey $IssueKey -TransitionName "Done"
    }

    return @{
        status = "success"
        message = "Password successfully reset for $UPN"
    }
}
catch {
    Write-SDLog "Password reset failed: $_"

    if ($IssueKey) {
        Add-JiraComment -Jira $jira -IssueKey $IssueKey -Comment "Password reset **failed** for $UPN. Investigation required."
        Set-JiraTransition -Jira $jira -IssueKey $IssueKey -TransitionName "Failed"
    }

    throw
}
finally {
    Remove-PSSession $session
}
