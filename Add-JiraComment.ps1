function Add-JiraComment {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [pscustomobject]$Jira,

        [Parameter(Mandatory)]
        [string]$IssueKey,

        [Parameter(Mandatory)]
        [string]$Comment
    )

    $body = @{
        body = $Comment
    }

    Invoke-JiraApi -Jira $Jira -Method "POST" -Endpoint "issue/$IssueKey/comment" -Body $body
}
