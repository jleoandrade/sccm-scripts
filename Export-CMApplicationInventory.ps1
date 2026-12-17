<#
.SYNOPSIS
    Exports the inventory of every MECM/SCCM Application
    (Software Library > Application Management > Applications):
    name, Deployment Type, technology, Content Location,
    Installation Program and Uninstall Program.

.DESCRIPTION
    READ-ONLY script: it changes nothing on the site.
    Writes one line per Deployment Type (an Application can have several).

.EXAMPLE
    .\Export-CMApplicationInventory.ps1 -SiteCode ABC
    .\Export-CMApplicationInventory.ps1 -SiteCode ABC -OutputPath C:\Temp\apps.csv -TestContent

.NOTES
    - Run in Windows PowerShell 5.1 on a computer with the MECM console installed.
    - The account needs at least Read permission on the Applications (RBAC).
#>

param(
    [Parameter(Mandatory)]
    [string]$SiteCode,                                                    # Site code, e.g. ABC

    [string]$OutputPath = "$env:USERPROFILE\Desktop\CM_Applications.csv", # ABSOLUTE path of the output CSV

    [switch]$TestContent                                                  # If set, tests whether the source folder exists
)

# 1. Build the module path from the variable created by the console installer
#    (SMS_ADMIN_UI_PATH points to ...\AdminConsole\bin\i386; the .psd1 is in ...\AdminConsole\bin)
$modulePath = Join-Path (Split-Path $env:SMS_ADMIN_UI_PATH -Parent) 'ConfigurationManager.psd1'

# 2. Load the module; if it fails (console not installed), the script stops here
Import-Module $modulePath -ErrorAction Stop

# 3. Save the current folder to return to it at the end
$originalLocation = Get-Location

# 4. Enter the site "drive" (e.g. ABC:) - the CM cmdlets only work inside it
Set-Location "$($SiteCode):" -ErrorAction Stop

try {
    # 5. Get every Application (latest revision), including the XML with the Deployment Types.
    #    Do NOT use -Fast here: -Fast leaves out exactly the SDMPackageXML we need.
    $apps = Get-CMApplication
    Write-Host "Applications found: $($apps.Count)" -ForegroundColor Cyan

    # 6. Go through each Application and collect the report lines in $result
    $result = foreach ($app in $apps) {

        # 7. Convert the XML (SDMPackageXML) into a navigable object, using the CM SDK's own class
        $sdm = [Microsoft.ConfigurationManagement.ApplicationManagement.Serialization.SccmSerializer]::DeserializeFromString($app.SDMPackageXML, $true)

        # 8. Application without a Deployment Type: record it anyway, so it shows up in the review
        if ($sdm.DeploymentTypes.Count -eq 0) {
            [pscustomobject]@{
                ApplicationName  = $app.LocalizedDisplayName
                SoftwareVersion  = $app.SoftwareVersion
                DeploymentType   = '(no Deployment Type)'
                Technology       = $null
                ContentLocation  = $null
                InstallProgram   = $null
                UninstallProgram = $null
                ContentExists    = $null
            }
            continue
        }

        # 9. One line per Deployment Type
        foreach ($dt in $sdm.DeploymentTypes) {

            # 10. Content Location: first content source of the installer (the UNC path on the Content tab)
            $location = ($dt.Installer.Contents | Select-Object -First 1).Location

            # 11. Optional: test whether the folder exists. The FileSystem:: prefix is required because
            #     we are inside the CM drive (ABC:), not the file system provider
            $exists = $null
            if ($TestContent -and $location) {
                $exists = Test-Path -LiteralPath "FileSystem::$location"
            }

            # 12. Build the line. For types such as App-V or .appx packages the commands are empty - this is expected
            [pscustomobject]@{
                ApplicationName  = $app.LocalizedDisplayName
                SoftwareVersion  = $app.SoftwareVersion
                DeploymentType   = $dt.Title
                Technology       = $dt.Technology              # MSI, Script, AppV5X, Deeplink, etc.
                ContentLocation  = $location
                InstallProgram   = $dt.Installer.InstallCommandLine
                UninstallProgram = $dt.Installer.UninstallCommandLine
                ContentExists    = $exists
            }
        }
    }
}
finally {
    # 13. ALWAYS return to the original folder, even if an error happens midway
    Set-Location $originalLocation
}

# 14. Export the CSV outside the CM drive. ';' delimiter so it opens directly in Excel with pt-BR regional settings
$result | Sort-Object ApplicationName, DeploymentType |
    Export-Csv -Path $OutputPath -NoTypeInformation -Encoding UTF8 -Delimiter ';'

Write-Host "Lines exported: $(@($result).Count) -> $OutputPath" -ForegroundColor Green
