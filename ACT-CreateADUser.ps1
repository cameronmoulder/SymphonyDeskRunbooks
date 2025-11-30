param(
    [string]$FirstName,
    [string]$LastName,
    [string]$DisplayName,
    [string]$UPN,

    # Optional HR metadata
    [string]$Department,
    [string]$Title,
    [string]$Office,
    [string]$ManagerUPN,

    # Jira issue reference
    [string]$IssueKey
)

Import-Module "C:\SymphonyDesk\Framework\SymphonyDeskFramework.psm1" -Force

Write-SDLog "Starting AD user creation for $UPN"

# --------------------------------------------------------------------
# Load SymphonyDesk Configuration & Credentials
# --------------------------------------------------------------------
$sd     = Get-SDConfig -Customer "Contoso"
$cred   = Get-SDCredential -Secrets $sd.Secrets
$jira   = Connect-Jira -Config $sd.Config -Secrets $sd.Secrets

$domainController = $sd.Config.DomainController
$ouPath           = $sd.Config.DefaultOU

Write-SDLog "Connecting to domain controller $domainController"

# --------------------------------------------------------------------
# Connect to Active Directory
# --------------------------------------------------------------------
$session = New-PSSession -ComputerName $domainController -Credential $cred
Invoke-Command -Session $session -ScriptBlock { Import-Module ActiveDirectory }

Write-SDLog "Connected to Active Directory"

# --------------------------------------------------------------------
# Build AD User Object
# --------------------------------------------------------------------
$userProps = @{
    Name              = $DisplayName
    DisplayName       = $DisplayName
    SamAccountName    = $UPN.Split("@")[0]
    UserPrincipalName = $UPN
    Path              = $ouPath
    Enabled           = $true
}

if ($FirstName)  { $userProps["GivenName"] = $FirstName }
if ($LastName)   { $userProps["Surname"] = $LastName }
if ($Title)      { $userProps["Title"] = $Title }
if ($Department) { $userProps["Department"] = $Department }
if ($Office)     { $userProps["Office"] = $Office }

# --------------------------------------------------------------------
# Manager Lookup (optional)
# --------------------------------------------------------------------
if ($ManagerUPN) {
    Write-SDLog "Resolving manager '$ManagerUPN'"

    $managerDN = Invoke-Command -Session $session -ScriptBlock {
        param($ManagerUPN)
        Get-ADUser -Filter "UserPrincipalName -eq '$ManagerUPN'" |
            Select-Object -ExpandProperty DistinguishedName
    } -ArgumentList $ManagerUPN

    if ($managerDN) {
        Write-SDLog "Manager resolved: $managerDN"
        $userProps["Manager"] = $managerDN
    }
    else {
        Write-SDLog "Manager not found, skipping manager assignment"
    }
}

# --------------------------------------------------------------------
# Create AD User
# --------------------------------------------------------------------
Write-SDLog "Creating AD user $UPN"

try {
    Invoke-Command -Session $session -ScriptBlock {
        param($props)
        New-ADUser @props
    } -ArgumentList $userProps

    Write-SDLog "AD user created for $UPN"

    # ----------------------------
    # Jira success updates
    # ----------------------------
    Add-JiraComment    -Jira $jira -IssueKey $IssueKey -Comment "AD User created successfully for **$UPN**."
    Set-JiraTransition -Jira $jira -IssueKey $IssueKey -TransitionName "Done"

    return "success"
}
catch {
    $err = $_.ToString()

    Write-SDLog "Error creating AD user: $err"

    # ----------------------------
    # Jira failure updates
    # ----------------------------
    Add-JiraComment    -Jira $jira -IssueKey $IssueKey -Comment "❌ AD user creation failed: $err"
    Set-JiraTransition -Jira $jira -IssueKey $IssueKey -TransitionName "Failed"

    throw
}
finally {
    Remove-PSSession $session
}
