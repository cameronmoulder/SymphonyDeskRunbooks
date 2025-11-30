param(
    [string]$UserUPN,     # User to add
    [string]$GroupName,   # Display Name or SamAccountName of the AD group
    [string]$IssueKey     # Jira reference
)

Import-Module "C:\SymphonyDesk\Framework\SymphonyDeskFramework.psm1" -Force

Write-SDLog "Starting AddUserToGroup: $UserUPN → $GroupName"

# --------------------------------------------------------------------
# Load SymphonyDesk Config & Credentials
# --------------------------------------------------------------------
$sd         = Get-SDConfig -Customer "Contoso"
$cred       = Get-SDCredential -Secrets $sd.Secrets
$jira       = Connect-Jira -Config $sd.Config -Secrets $sd.Secrets

$domainController = $sd.Config.DomainController

# --------------------------------------------------------------------
# Connect to AD
# --------------------------------------------------------------------
Write-SDLog "Connecting to AD domain controller: $domainController"

$session = New-PSSession -ComputerName $domainController -Credential $cred
Invoke-Command -Session $session -ScriptBlock { Import-Module ActiveDirectory }

Write-SDLog "Connected to Active Directory"

try {
    # --------------------------
    # Resolve the User
    # --------------------------
    Write-SDLog "Resolving user $UserUPN"

    $userDN = Invoke-Command -Session $session -ScriptBlock {
        param($UserUPN)
        $u = Get-ADUser -Filter "UserPrincipalName -eq '$UserUPN'"
        if ($null -eq $u) { throw "User not found: $UserUPN" }
        return $u.DistinguishedName
    } -ArgumentList $UserUPN

    Write-SDLog "User DN: $userDN"


    # --------------------------
    # Resolve the Group
    # --------------------------
    Write-SDLog "Resolving group $GroupName"

    $groupDN = Invoke-Command -Session $session -ScriptBlock {
        param($GroupName)

        # Attempt both SamAccountName and DisplayName matching
        $g = Get-ADGroup -Filter "SamAccountName -eq '$GroupName' -or Name -eq '$GroupName'"
        if ($null -eq $g) { throw "Group not found: $GroupName" }
        return $g.DistinguishedName

    } -ArgumentList $GroupName

    Write-SDLog "Group DN: $groupDN"


    # --------------------------
    # Add User to Group
    # --------------------------
    Write-SDLog "Adding user to group"

    Invoke-Command -Session $session -ScriptBlock {
        param($userDN, $groupDN)
        Add-ADGroupMember -Identity $groupDN -Members $userDN -Confirm:$false
    } -ArgumentList $userDN, $groupDN

    Write-SDLog "User successfully added to group"


    # --------------------------
    # Jira Success Updates
    # --------------------------
    Add-JiraComment -Jira $jira -IssueKey $IssueKey `
        -Comment "User **$UserUPN** successfully added to **$GroupName**."

    Set-JiraTransition -Jira $jira -IssueKey $IssueKey -TransitionName "Done"


    return "success"
}
catch {
    $err = $_.ToString()
    Write-SDLog "Failed to add user to group: $err"

    Add-JiraComment -Jira $jira -IssueKey $IssueKey `
        -Comment "❌ Failed to add user **$UserUPN** to **$GroupName**: $err"

    Set-JiraTransition -Jira $jira -IssueKey $IssueKey -TransitionName "Failed"

    throw
}
finally {
    Remove-PSSession $session
}
