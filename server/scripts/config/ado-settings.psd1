# Azure DevOps organization and project used by the report and analyzer scripts (read by reports\ado-config.ps1).
# Do not put tokens or credentials here; sign-in stays in ado-config.ps1 (Connect-AzAccount).
@{
	Organization = 'hso-global'      # Azure DevOps organization name, used in https://dev.azure.com/<Organization>
	Project      = 'HSO Global ERP'  # Azure DevOps project name inside the organization
}
